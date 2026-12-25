//
//  SpotifyTrackMatcher.swift
//  Nugget
//
//  Lazily resolves a synced Spotify track ("sp_<spotifyId>") to the best
//  matching YouTube Music song (videoId) and caches the mapping in SQLite so
//  subsequent plays/downloads reuse the YouTube Premium or normal audio path.
//

import Foundation

enum SpotifyMatchError: LocalizedError {
    case trackNotFound(String)
    case noYouTubeMatch(String)

    var errorDescription: String? {
        switch self {
        case .trackNotFound(let id):
            return "Spotify track metadata not found for \(id)."
        case .noYouTubeMatch(let title):
            return "No YouTube match found for \"\(title)\"."
        }
    }
}

actor SpotifyTrackMatcher {
    static let shared = SpotifyTrackMatcher()

    private var inflight: [String: Task<SongItem, Error>] = [:]

    private init() {}

    nonisolated static func isSyntheticId(_ videoId: String) -> Bool {
        SpotifyTrackEntity.isSyntheticVideoId(videoId)
    }

    /// Resolves any `SongItem` (which may carry a `"sp_<id>"` synthetic videoId)
    /// into a playable `SongItem` with a real YouTube `videoId`.
    func resolveSongItem(for song: SongItem) async throws -> SongItem {
        guard let spotifyId = SpotifyTrackEntity.spotifyTrackId(fromSynthetic: song.videoId) else {
            return song
        }
        return try await resolve(spotifyTrackId: spotifyId, fallbackSong: song)
    }

    /// Resolves a `"sp_<id>"` synthetic videoId using stored Spotify metadata or
    /// the current `NowPlaying` queue item.
    func resolve(syntheticVideoId: String) async throws -> SongItem {
        guard let spotifyId = SpotifyTrackEntity.spotifyTrackId(fromSynthetic: syntheticVideoId) else {
            throw SpotifyMatchError.trackNotFound(syntheticVideoId)
        }
        let queueSong = await MainActor.run {
            NowPlaying.shared.queueSongs.first { $0.videoId == syntheticVideoId }
        }
        return try await resolve(spotifyTrackId: spotifyId, fallbackSong: queueSong)
    }

    func resolve(spotifyTrackId: String, fallbackSong: SongItem? = nil) async throws -> SongItem {
        let stored = try? await SpotifyLibraryStore.shared.fetchTrack(id: spotifyTrackId)
        if let stored, let cachedVideoId = stored.youtubeVideoId, !cachedVideoId.isEmpty {
            return stored.toSongItem()
        }

        if let existingTask = inflight[spotifyTrackId] {
            return try await existingTask.value
        }

        let task = Task<SongItem, Error> {
            let title: String
            let artist: String
            let album: String?
            let duration: Int
            let thumbnailUrl: String?
            let isExplicit: Bool
            let likeStatus: String?

            if let stored {
                title = stored.title
                artist = stored.artistName
                album = stored.albumName
                duration = stored.duration
                thumbnailUrl = stored.thumbnailUrl
                isExplicit = stored.isExplicit
                likeStatus = stored.liked ? "LIKE" : nil
            } else if let fallbackSong {
                title = fallbackSong.title
                artist = fallbackSong.artists.map(\.name).joined(separator: ", ")
                album = fallbackSong.album
                duration = fallbackSong.duration
                thumbnailUrl = fallbackSong.thumbnailUrl
                isExplicit = fallbackSong.isExplicit
                likeStatus = fallbackSong.likeStatus
            } else {
                throw SpotifyMatchError.trackNotFound(spotifyTrackId)
            }

            guard let matched = try await searchBestYouTubeMatch(
                title: title,
                artist: artist,
                album: album,
                expectedDuration: duration,
                isExplicit: isExplicit
            ) else {
                throw SpotifyMatchError.noYouTubeMatch("\(title) - \(artist)")
            }

            try? await SpotifyLibraryStore.shared.saveMatchedYouTubeVideoId(
                matched.videoId,
                forSpotifyTrackId: spotifyTrackId
            )

            let resolved = SongItem(
                videoId: matched.videoId,
                title: title,
                artists: stored?.toSongItem().artists ?? fallbackSong?.artists ?? matched.artists,
                album: album ?? matched.album,
                albumId: matched.albumId,
                duration: matched.duration > 0 ? matched.duration : duration,
                thumbnailUrl: thumbnailUrl ?? matched.thumbnailUrl,
                isExplicit: isExplicit,
                playlistId: fallbackSong?.playlistId,
                likeStatus: likeStatus ?? fallbackSong?.likeStatus,
                musicVideoType: matched.musicVideoType
            )

            Log.spotify.info(
                "Matched Spotify track '\(title)' by '\(artist)' (\(spotifyTrackId)) -> \(matched.videoId) ('\(matched.title)')"
            )
            await MainActor.run {
                NotificationCenter.default.post(
                    name: .spotifyTrackMatched,
                    object: nil,
                    userInfo: ["spotifyTrackId": spotifyTrackId, "videoId": matched.videoId]
                )
            }
            return resolved
        }

        inflight[spotifyTrackId] = task
        defer { inflight.removeValue(forKey: spotifyTrackId) }
        return try await task.value
    }

    // MARK: - YouTube Music search & scoring

    private static let songsFilterParams = "EgWKAQIIAWoKEAMQBBAKEAkQEA=="

    private func searchBestYouTubeMatch(
        title: String,
        artist: String,
        album: String?,
        expectedDuration: Int,
        isExplicit: Bool
    ) async throws -> SongItem? {
        let queries = SpotifyMatchScorer.buildSearchQueries(title: title, artist: artist, album: album)
        guard !queries.isEmpty else { return nil }

        // Pass 1: Search YouTube Music's Songs shelf for proper artist, album, duration, and ATV metadata.
        var bestSong: SongItem?
        var bestScore = Int.min

        for query in queries {
            let raw = try await InnerTubeClient.nuggetShared.search(
                query: query,
                params: Self.songsFilterParams,
                client: .webRemix
            )
            let candidates = Self.extractSongCandidates(from: raw)
            if let ranked = bestCandidate(
                from: candidates,
                wantTitle: title,
                wantArtist: artist,
                wantAlbum: album,
                expectedDuration: expectedDuration,
                wantExplicit: isExplicit
            ) {
                if ranked.score > bestScore {
                    bestScore = ranked.score
                    bestSong = ranked.song
                }
                if ranked.isHighConfidence {
                    return ranked.song
                }
            }
        }

        if let bestSong {
            return bestSong
        }

        // Pass 2: Unfiltered fallback when the Songs shelf returned no valid match.
        let fallbackQueries = Array(queries.prefix(2))
        for query in fallbackQueries {
            let raw = try await InnerTubeClient.nuggetShared.search(
                query: query,
                params: nil,
                client: .webRemix
            )
            let candidates = Self.extractSongCandidates(from: raw)
            if let ranked = bestCandidate(
                from: candidates,
                wantTitle: title,
                wantArtist: artist,
                wantAlbum: album,
                expectedDuration: expectedDuration,
                wantExplicit: isExplicit
            ), ranked.score > bestScore {
                bestScore = ranked.score
                bestSong = ranked.song
                if ranked.isHighConfidence {
                    return ranked.song
                }
            }
        }

        if bestSong == nil {
            Log.spotify.warning("No confident YouTube match for '\(title)' by '\(artist)' album='\(album ?? "")' dur=\(expectedDuration)s")
        }
        return bestSong
    }

    private static func extractSongCandidates(from raw: [String: Any]) -> [SongItem] {
        var seen = Set<String>()
        var result: [SongItem] = []
        for section in SearchParser.parseSearchResults(from: raw) {
            for item in section.items {
                guard case .song(let song) = item,
                      !song.artists.isEmpty,
                      seen.insert(song.videoId).inserted
                else { continue }
                result.append(song)
            }
        }
        return result
    }

    private func bestCandidate(
        from candidates: [SongItem],
        wantTitle: String,
        wantArtist: String,
        wantAlbum: String?,
        expectedDuration: Int,
        wantExplicit: Bool
    ) -> (song: SongItem, score: Int, isHighConfidence: Bool)? {
        guard !candidates.isEmpty else { return nil }

        var bestScore = Int.min
        var bestHighConfidence = false
        var bestSong: SongItem?

        for (index, candidate) in candidates.enumerated() {
            guard let ranked = SpotifyMatchScorer.score(
                wantTitle: wantTitle,
                wantArtist: wantArtist,
                wantAlbum: wantAlbum,
                wantDuration: expectedDuration,
                wantExplicit: wantExplicit,
                gotTitle: candidate.title,
                gotArtists: candidate.artists.map(\.name),
                gotAlbum: candidate.album,
                gotDuration: candidate.duration,
                gotExplicit: candidate.isExplicit ? true : nil,
                gotIsMusicVideo: candidate.isMusicVideo,
                gotMusicVideoType: candidate.musicVideoType,
                resultIndex: index,
                targetIsYouTube: true
            ) else { continue }

            if ranked.score > bestScore {
                bestScore = ranked.score
                bestHighConfidence = ranked.isHighConfidence
                bestSong = candidate
            }
        }

        guard let bestSong else { return nil }
        return (bestSong, bestScore, bestHighConfidence)
    }
}

// MARK: - Strict bidirectional track matching

enum SpotifyMatchScorer {
    struct ScoreResult: Sendable {
        let score: Int
        let isHighConfidence: Bool
    }

    struct ParsedTitle: Sendable {
        let coreTitle: String
        let normalizedTitle: String
        let digits: [String]
        let featuredArtists: [String]
        let versionTags: Set<String>
    }

    static let minimumAcceptScore = 155
    static let highConfidenceScore = 250

    private static let versionTagPatterns: [(tag: String, pattern: String)] = [
        ("live", #"\b(?:live(?:\s+(?:at|from|in|on))?|concert|in concert)\b"#),
        ("acoustic", #"\b(?:acoustic|unplugged|stripped)\b"#),
        ("remix", #"\b(?:remix(?:ed)?|rework|vip(?:\s+mix)?|bootleg|flip|mashup)\b"#),
        ("instrumental", #"\b(?:instrumental|backing\s+track|off\s+vocal|no\s+vocals?)\b"#),
        ("karaoke", #"\bkaraoke\b"#),
        ("cover", #"\b(?:cover|tribute|originally\s+performed|made\s+famous|in\s+the\s+style\s+of)\b"#),
        ("slowed", #"\b(?:slowed|reverb|screwed|chopped)\b"#),
        ("spedup", #"\b(?:sped\s+up|speed\s+up|nightcore)\b"#),
        ("lofi", #"\b(?:lofi|lo\s+fi)\b"#),
        ("8d", #"\b8d(?:\s+audio)?\b"#),
        ("demo", #"\bdemo\b"#),
        ("acapella", #"\b(?:a\s*cappella|acapella)\b"#),
        ("extended", #"\b(?:extended(?:\s+(?:mix|version))?|club\s+mix)\b"#),
        ("orchestral", #"\b(?:orchestral|symphonic|piano\s+version|guitar\s+version)\b"#),
        ("dub", #"\bdub(?:\s+(?:mix|version))?\b"#)
    ]

    private static let editionNoisePattern =
        #"(?:[\(\[]\s*(?:deluxe|expanded|special|anniversary|collector'?s?|limited|bonus|super\s+deluxe|complete|platinum|standard)"# +
        #"[^)\]]*[\)\]]|\s*-\s*(?:single|ep|deluxe|expanded|special|remaster(?:ed)?).*$)"#

    private static let bracketedPackagingPattern =
        #"[\(\[]\s*(?:official|lyric(?:al)?|music\s+video|video|audio|visuali[sz]er|"# +
        #"from\s|hd|hq|4k|m\/v|mv|full\s+(?:song|audio|video)|topic|explicit|clean)[^)\]]*[\)\]]"#

    private static let packagingNoisePatterns: [String] = [
        #"【[^】]*】"#,
        #"「[^」]*」"#,
        #"『[^』]*』"#,
        bracketedPackagingPattern,
        #"\b(?:official\s+(?:music\s+video|lyric\s+video|video|audio|visuali[sz]er)|lyric(?:al)?\s+video|full\s+song|4k\s+video|m\/v)\b"#
    ]

    private static let remasterNoisePatterns: [String] = [
        #"[\(\[]\s*(?:\d{4}\s+)?remaster(?:ed)?(?:\s+\d{4})?\s*[\)\]]"#,
        #"-\s*(?:\d{4}\s+)?remaster(?:ed)?(?:\s+\d{4})?\s*$"#,
        #"[\(\[]\s*(?:radio\s+edit|single\s+version|album\s+version|original\s+mix|stereo|mono|bonus\s+track|deluxe(?:\s+edition)?)\s*[\)\]]"#,
        #"-\s*(?:radio\s+edit|single\s+version|album\s+version|original\s+mix|stereo|mono|bonus\s+track)\s*$"#
    ]

    private static let featurePatterns: [String] = [
        #"[\(\[]\s*(?:feat\.?|ft\.?|featuring|with)\s+([^)\]]+)[\)\]]"#,
        #"\s+(?:feat\.?|ft\.?|featuring)\s+(.+)$"#
    ]

    private static let channelKeywords: [String] = [
        "music", "official", "records", "record", "vevo", "topic",
        "tv", "studio", "studios", "entertainment", "channel", "lyrics", "lyric", "mv", "4k"
    ]

    // MARK: - Public API

    static func buildSearchQueries(title: String, artist: String, album: String?) -> [String] {
        let (extractedTitle, extractedArtist) = extractArtistAndTitle(rawTitle: title, rawArtist: artist)
        let parsed = parseTitle(extractedTitle)
        let cleanTitle = parsed.coreTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedArtists = splitArtists(extractedArtist)
        let primaryArtist = cleanedArtists.first ?? cleanArtist(extractedArtist)
        let cleanedAlbum = album.map { cleanAlbum($0) }.flatMap { $0.isEmpty ? nil : $0 }

        var queries: [String] = []
        var seen = Set<String>()
        func add(_ q: String) {
            let trimmed = q.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            guard !trimmed.isEmpty, seen.insert(trimmed.lowercased()).inserted else { return }
            queries.append(trimmed)
        }

        if let cleanedAlbum, normalizeText(cleanedAlbum) != normalizeText(cleanTitle) {
            add("\(cleanTitle) \(primaryArtist) \(cleanedAlbum)")
        }
        add("\(cleanTitle) \(primaryArtist)")
        if cleanedArtists.count > 1 {
            add("\(cleanTitle) \(cleanedArtists.joined(separator: " "))")
        }
        add("\(extractedTitle) \(extractedArtist)")
        return queries
    }

    static func isConfidentMatch(
        wantTitle: String,
        wantArtist: String,
        wantAlbum: String?,
        wantDuration: Int,
        gotTitle: String,
        gotArtists: [String],
        gotAlbum: String?,
        gotDuration: Int,
        targetIsYouTube: Bool
    ) -> Bool {
        score(
            wantTitle: wantTitle,
            wantArtist: wantArtist,
            wantAlbum: wantAlbum,
            wantDuration: wantDuration,
            wantExplicit: nil,
            gotTitle: gotTitle,
            gotArtists: gotArtists,
            gotAlbum: gotAlbum,
            gotDuration: gotDuration,
            gotExplicit: nil,
            gotIsMusicVideo: false,
            gotMusicVideoType: nil,
            resultIndex: 0,
            targetIsYouTube: targetIsYouTube
        ) != nil
    }

    static func score(
        wantTitle: String,
        wantArtist: String,
        wantAlbum: String?,
        wantDuration: Int,
        wantExplicit: Bool?,
        gotTitle: String,
        gotArtists: [String],
        gotAlbum: String?,
        gotDuration: Int,
        gotExplicit: Bool?,
        gotIsMusicVideo: Bool,
        gotMusicVideoType: String?,
        resultIndex: Int,
        targetIsYouTube: Bool
    ) -> ScoreResult? {
        let (normWantTitleRaw, normWantArtistRaw) = extractArtistAndTitle(rawTitle: wantTitle, rawArtist: wantArtist)
        let parsedWant = parseTitle(normWantTitleRaw)
        let parsedGot = parseTitle(gotTitle)

        guard !parsedWant.normalizedTitle.isEmpty, !parsedGot.normalizedTitle.isEmpty else {
            return nil
        }

        // 1. Version tag hard gate (reject studio <-> remix/live/acoustic/slowed/cover/instrumental/karaoke)
        let wantTags = parsedWant.versionTags
        var gotTags = parsedGot.versionTags
        let albumAndArtist = "\(gotAlbum ?? "") \(gotArtists.joined(separator: " "))"
        if !wantTags.contains("karaoke"), containsMatch(in: albumAndArtist, pattern: #"\bkaraoke\b"#) {
            gotTags.insert("karaoke")
        }
        if !wantTags.contains("cover"),
           containsMatch(in: albumAndArtist, pattern: #"\b(?:tribute\s+band|originally\s+performed|made\s+famous|in\s+the\s+style\s+of)\b"#) {
            gotTags.insert("cover")
        }
        if wantTags != gotTags {
            return nil
        }

        // 2. Digit / part number hard gate (prevents "Song 1" matching "Song 2")
        if parsedWant.digits != parsedGot.digits {
            return nil
        }

        // 3. Title similarity hard gate
        guard let titleScore = scoreTitle(want: parsedWant.normalizedTitle, got: parsedGot.normalizedTitle) else {
            return nil
        }

        // 4. Artist similarity hard gate
        let wantArtistList = mergeUniqueArtists(
            primary: splitArtists(normWantArtistRaw),
            extra: parsedWant.featuredArtists
        )
        let gotArtistList = mergeUniqueArtists(
            primary: gotArtists.flatMap { splitArtists($0) },
            extra: parsedGot.featuredArtists
        )
        guard !wantArtistList.isEmpty, !gotArtistList.isEmpty,
              let artistEval = scoreArtists(want: wantArtistList, got: gotArtistList)
        else {
            return nil
        }

        // 5. Duration scoring + hard gate
        let durationScore: Int
        if wantDuration > 0 && gotDuration > 0 {
            let diff = abs(gotDuration - wantDuration)
            let maxAllowed = min(45, max(20, Int(Double(wantDuration) * 0.15)))
            guard diff <= maxAllowed else { return nil }
            if diff <= 2 {
                durationScore = 60
            } else if diff <= 5 {
                durationScore = 45
            } else if diff <= 10 {
                durationScore = 25
            } else if diff <= 15 {
                durationScore = 0
            } else {
                durationScore = -30
            }
        } else {
            durationScore = -10
        }

        // 6. Album bonus / soft mismatch penalty
        let albumScore = scoreAlbum(want: wantAlbum, got: gotAlbum)

        // 7. Explicitness tie-breaker (only when both sides explicitly know)
        var extraScore = max(0, 6 - resultIndex)
        if let wantExplicit, let gotExplicit {
            extraScore += (wantExplicit == gotExplicit) ? 8 : -8
        }

        // 8. Prefer official YouTube audio art-tracks over music videos
        if targetIsYouTube {
            if gotMusicVideoType == "MUSIC_VIDEO_TYPE_ATV" {
                extraScore += 30
            }
            extraScore += gotIsMusicVideo ? -15 : 20
        }

        let total = titleScore.score + artistEval.score + durationScore + albumScore + extraScore
        guard total >= minimumAcceptScore else { return nil }

        let albumCompatible = albumScore >= 0
        let durationClose = (wantDuration <= 0 || gotDuration <= 0) ? false : abs(gotDuration - wantDuration) <= 5
        let isHigh = total >= highConfidenceScore
            && titleScore.exact
            && artistEval.primaryMatched
            && durationClose
            && albumCompatible

        return ScoreResult(score: total, isHighConfidence: isHigh)
    }
}

extension SpotifyMatchScorer {
    // MARK: - Component scorers

    private static func scoreTitle(want: String, got: String) -> (score: Int, exact: Bool)? {
        if want == got {
            return (120, true)
        }
        let wantTokens = want.split(separator: " ").map(String.init)
        let gotTokens = got.split(separator: " ").map(String.init)
        let dice = diceSimilarity(Set(wantTokens), Set(gotTokens))
        let lev = levenshteinSimilarity(want, got)

        if dice >= 0.85 || lev >= 0.86 {
            return (95, false)
        }
        if lev >= 0.74 {
            return (65, false)
        }
        let wantSet = Set(wantTokens)
        let gotSet = Set(gotTokens)
        let lengthRatio = Double(min(want.count, got.count)) / Double(max(1, max(want.count, got.count)))
        if !wantSet.isEmpty, wantSet.isSubset(of: gotSet), lengthRatio >= 0.65 {
            return (60, false)
        }
        return nil
    }

    private static func scoreArtists(want: [String], got: [String]) -> (score: Int, primaryMatched: Bool)? {
        let normWant = want.map { stripLeadingThe(normalizeText($0)) }.filter { !$0.isEmpty }
        let normGot = got.map { stripLeadingThe(normalizeText($0)) }.filter { !$0.isEmpty }
        guard let wantPrimary = normWant.first, let gotPrimary = normGot.first else { return nil }

        func artistsMatch(_ a: String, _ b: String) -> Bool {
            if a == b { return true }
            let tokensA = Set(a.split(separator: " ").map(String.init))
            let tokensB = Set(b.split(separator: " ").map(String.init))
            if diceSimilarity(tokensA, tokensB) >= 0.8 { return true }
            return levenshteinSimilarity(a, b) >= 0.88 && min(a.count, b.count) >= 4
        }

        let primaryMatchesPrimary = artistsMatch(wantPrimary, gotPrimary)
        let primaryInGot = primaryMatchesPrimary || normGot.contains { artistsMatch(wantPrimary, $0) }

        var matchedCount = 0
        for w in normWant where normGot.contains(where: { artistsMatch(w, $0) }) {
            matchedCount += 1
        }

        guard matchedCount > 0 || primaryInGot else {
            return nil
        }

        var score = 0
        if primaryMatchesPrimary {
            score += 55
        } else if primaryInGot {
            score += 35
        }

        let overlapRatio = Double(matchedCount) / Double(max(1, normWant.count))
        score += Int((overlapRatio * 45).rounded())

        if matchedCount == normWant.count {
            score += 20
        }
        if normWant.count == normGot.count && matchedCount == normWant.count {
            score += 10
        }
        return (score, primaryMatchesPrimary)
    }

    private static func scoreAlbum(want: String?, got: String?) -> Int {
        guard let want, !want.isEmpty, let got, !got.isEmpty else { return 0 }
        let normWant = normalizeText(cleanAlbum(want))
        let normGot = normalizeText(cleanAlbum(got))
        guard !normWant.isEmpty, !normGot.isEmpty else { return 0 }

        if normWant == normGot {
            return 45
        }
        let wantTokens = Set(normWant.split(separator: " ").map(String.init))
        let gotTokens = Set(normGot.split(separator: " ").map(String.init))
        if diceSimilarity(wantTokens, gotTokens) >= 0.75 {
            return 25
        }
        if (normGot.contains(normWant) || normWant.contains(normGot)),
           min(normWant.count, normGot.count) >= 4 {
            return 25
        }
        return -15
    }

    // MARK: - Text parsing helpers

    static func extractArtistAndTitle(rawTitle: String, rawArtist: String) -> (title: String, artist: String) {
        let trimmedArtist = rawArtist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isChannelLike(trimmedArtist) else {
            return (rawTitle, rawArtist)
        }
        for sep in [" - ", " – ", " — "] {
            if let range = rawTitle.range(of: sep) {
                let left = String(rawTitle[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                let right = String(rawTitle[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !left.isEmpty, !right.isEmpty {
                    return (right, left)
                }
            }
        }
        return (rawTitle, rawArtist)
    }

    static func parseTitle(_ raw: String) -> ParsedTitle {
        var working = raw
        if let pipe = working.range(of: " | ") {
            working = String(working[..<pipe.lowerBound])
        }

        // Remove packaging noise before checking version tags so "(Official Lyric Video)" does not pollute tags.
        for pattern in packagingNoisePatterns {
            working = replacing(working, pattern: pattern, with: " ")
        }

        // Extract featured artists and strip feat. clauses from the core title.
        var featured: [String] = []
        for pattern in featurePatterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { continue }
            let nsRange = NSRange(working.startIndex..., in: working)
            for match in regex.matches(in: working, range: nsRange) {
                if match.numberOfRanges > 1, let r = Range(match.range(at: 1), in: working) {
                    featured.append(contentsOf: splitArtists(String(working[r])))
                }
            }
            working = regex.stringByReplacingMatches(in: working, range: nsRange, withTemplate: " ")
        }

        // Strip remaster / edition / radio-edit noise.
        for pattern in remasterNoisePatterns {
            working = replacing(working, pattern: pattern, with: " ")
        }

        working = replacing(working, pattern: #"\s+"#, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if working.isEmpty {
            working = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let norm = normalizeText(working)
        var tags = Set<String>()
        for entry in versionTagPatterns where containsMatch(in: norm, pattern: entry.pattern) {
            tags.insert(entry.tag)
        }

        let digits = norm.split(separator: " ")
            .map(String.init)
            .filter { !$0.isEmpty && $0.allSatisfy(\.isNumber) }

        return ParsedTitle(
            coreTitle: working,
            normalizedTitle: norm,
            digits: digits,
            featuredArtists: featured,
            versionTags: tags
        )
    }

    static func cleanAlbum(_ raw: String) -> String {
        var out = replacing(raw, pattern: editionNoisePattern, with: " ")
        out = replacing(out, pattern: bracketedPackagingPattern, with: " ")
        out = replacing(out, pattern: #"\s+"#, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return out.isEmpty ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : out
    }

    static func cleanArtist(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in [" - topic", " – topic", " — topic", " - official"] {
            if s.lowercased().hasSuffix(suffix) {
                s = String(s.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        if s.lowercased().hasSuffix("vevo"), s.count > 4 {
            s = String(s.dropLast(4)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return s
    }

    static func splitArtists(_ raw: String) -> [String] {
        var normalizedSeparators = raw
        for pattern in [#"\s+(?:feat\.?|ft\.?|featuring|with|x|vs\.?)\s+"#] {
            normalizedSeparators = replacing(normalizedSeparators, pattern: pattern, with: ",")
        }
        let parts = normalizedSeparators
            .components(separatedBy: CharacterSet(charactersIn: ",&•·|/;"))
            .map { cleanArtist($0) }
            .filter { !$0.isEmpty }
        return parts
    }

    static func normalizeText(_ raw: String) -> String {
        var s = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if !hasScriptWithMeaningfulMarks(s) {
            s = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        }
        s = replacing(s, pattern: #"[\p{P}\p{S}]+"#, with: " ")
        s = replacing(s, pattern: #"\s+"#, with: " ")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func hasScriptWithMeaningfulMarks(_ s: String) -> Bool {
        s.unicodeScalars.contains { scalar in
            let v = scalar.value
            return (0x0590...0x0FFF).contains(v) || (0x3040...0x30FF).contains(v)
        }
    }

    private static func isChannelLike(_ name: String) -> Bool {
        let lower = name.lowercased()
        guard !lower.isEmpty else { return false }
        return channelKeywords.contains { lower.contains($0) }
    }

    private static func stripLeadingThe(_ s: String) -> String {
        s.hasPrefix("the ") && s.count > 4 ? String(s.dropFirst(4)) : s
    }

    private static func mergeUniqueArtists(primary: [String], extra: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for artist in primary + extra {
            let key = normalizeText(artist)
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            result.append(artist)
        }
        return result
    }

    private static func replacing(_ s: String, pattern: String, with template: String) -> String {
        s.replacingOccurrences(of: pattern, with: template, options: [.regularExpression, .caseInsensitive])
    }

    private static func containsMatch(in s: String, pattern: String) -> Bool {
        s.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    // MARK: - Similarity metrics

    private static func diceSimilarity(_ a: Set<String>, _ b: Set<String>) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        let overlap = a.intersection(b).count
        return (2 * Double(overlap)) / Double(a.count + b.count)
    }

    private static func levenshteinSimilarity(_ a: String, _ b: String) -> Double {
        let lhs = Array(a)
        let rhs = Array(b)
        if lhs == rhs { return 1 }
        if lhs.isEmpty || rhs.isEmpty { return 0 }

        var previous = Array(0...rhs.count)
        var current = Array(repeating: 0, count: rhs.count + 1)

        for (i, lc) in lhs.enumerated() {
            current[0] = i + 1
            for (j, rc) in rhs.enumerated() {
                let cost = (lc == rc) ? 0 : 1
                current[j + 1] = min(
                    previous[j + 1] + 1,
                    current[j] + 1,
                    previous[j] + cost
                )
            }
            swap(&previous, &current)
        }

        let distance = previous[rhs.count]
        return 1 - (Double(distance) / Double(max(lhs.count, rhs.count)))
    }
}
