//
//  LikeStore.swift
//  Nugget
//
//  Created on 28/08/2026.
//

import Combine
import Foundation
import GRDB

@MainActor
class LikeStore: ObservableObject {
    static let shared = LikeStore()

    private static let dislikedIdsKey = "likeStore.dislikedVideoIds"

    @Published private(set) var liked: [String: Bool] = [:]
    @Published private(set) var youtubeLiked: [String: Bool] = [:]
    @Published private(set) var spotifyLiked: [String: Bool] = [:]
    @Published private(set) var youtubeDisliked: [String: Bool] = [:]

    /// Maps a YouTube `videoId` -> Spotify track ID, and Spotify synthetic `videoId` -> Spotify track ID.
    private var videoIdToSpotifyId: [String: String] = [:]
    /// Maps a Spotify track ID -> matched YouTube `videoId`.
    private var spotifyIdToYouTubeId: [String: String] = [:]

    private var spotifyObserver: NSObjectProtocol?
    private var spotifyMatchObserver: NSObjectProtocol?

    private init() {
        loadPersistedDislikes()
        spotifyObserver = NotificationCenter.default.addObserver(
            forName: .spotifyLibraryUpdated,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { await self?.refresh() }
        }
        spotifyMatchObserver = NotificationCenter.default.addObserver(
            forName: .spotifyTrackMatched,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { await self?.refresh() }
        }
        Task { await refresh() }
    }

    var isSpotifyIntegrationEnabled: Bool {
        SpotifyAccountStore.shared.isLoggedIn
    }

    func isDisliked(videoId: String) -> Bool {
        if youtubeDisliked[videoId] == true {
            return true
        }
        if let spId = videoIdToSpotifyId[videoId],
           let mappedYtId = spotifyIdToYouTubeId[spId],
           youtubeDisliked[mappedYtId] == true {
            return true
        }
        return false
    }

    func filterDisliked(_ songs: [SongItem]) -> [SongItem] {
        songs.filter { !isDisliked(videoId: $0.videoId) }
    }

    func isLiked(videoId: String) -> Bool {
        if isSpotifyIntegrationEnabled {
            return isYouTubeLiked(videoId: videoId) || isSpotifyLiked(videoId: videoId)
        }
        return isYouTubeLiked(videoId: videoId)
    }

    func isLiked(song: SongItem) -> Bool {
        isLiked(videoId: song.videoId)
    }

    func isYouTubeLiked(videoId: String) -> Bool {
        if youtubeLiked[videoId] == true {
            return true
        }
        if let spId = videoIdToSpotifyId[videoId],
           let mappedYtId = spotifyIdToYouTubeId[spId],
           youtubeLiked[mappedYtId] == true {
            return true
        }
        return false
    }

    func isSpotifyLiked(videoId: String) -> Bool {
        guard isSpotifyIntegrationEnabled else { return false }
        if spotifyLiked[videoId] == true {
            return true
        }
        if let spId = videoIdToSpotifyId[videoId] ?? SpotifyTrackEntity.spotifyTrackId(fromSynthetic: videoId) {
            if spotifyLiked[spId] == true {
                return true
            }
            if let mappedYtId = spotifyIdToYouTubeId[spId], spotifyLiked[mappedYtId] == true {
                return true
            }
        }
        return false
    }

    func refresh() async {
        var ytDict: [String: Bool] = [:]
        var spDict: [String: Bool] = [:]
        var combined: [String: Bool] = [:]
        var vidToSp: [String: String] = [:]
        var spToVid: [String: String] = [:]

        let ytSongs = (try? await DatabaseService.shared.fetchAllLikedSongs()) ?? []
        for song in ytSongs where song.liked {
            ytDict[song.id] = true
            combined[song.id] = true
        }

        let spotifyConnected = SpotifyAccountStore.shared.isLoggedIn
        if spotifyConnected {
            let mappings = (try? await SpotifyLibraryStore.shared.fetchLikedTrackMappings()) ?? []
            for entry in mappings {
                let spId = entry.spotifyId
                let syntheticId = SpotifyTrackEntity.syntheticPrefix + spId
                spDict[spId] = true
                spDict[syntheticId] = true
                combined[syntheticId] = true
                vidToSp[syntheticId] = spId
                if let ytId = entry.youtubeVideoId, !ytId.isEmpty {
                    spDict[ytId] = true
                    combined[ytId] = true
                    vidToSp[ytId] = spId
                    spToVid[spId] = ytId
                }
            }
        }

        videoIdToSpotifyId = vidToSp
        spotifyIdToYouTubeId = spToVid
        youtubeLiked = ytDict
        spotifyLiked = spDict
        liked = combined
    }

    func dislike(song: SongItem) async {
        let videoId = song.videoId
        let previousYT = isYouTubeLiked(videoId: videoId)
        let sp = isSpotifyLiked(videoId: videoId)

        var nextDisliked = youtubeDisliked
        nextDisliked[videoId] = true
        if let spId = videoIdToSpotifyId[videoId], let mappedYt = spotifyIdToYouTubeId[spId] {
            nextDisliked[mappedYt] = true
        }
        youtubeDisliked = nextDisliked
        persistDislikes()

        applyOptimisticState(videoId: videoId, yt: false, sp: sp)

        do {
            try await SyncBridge.mutations.dislikeSong(videoId: videoId)
            await refresh()
        } catch {
            applyOptimisticState(videoId: videoId, yt: previousYT, sp: sp)
            await refresh()
            Log.sync.error("dislikeSong failed for videoId=\(videoId): \(error)")
        }
    }

    func toggle(song: SongItem) async {
        let videoId = song.videoId
        let spotifyConnected = SpotifyAccountStore.shared.isLoggedIn

        // Fallback to YouTube-only behavior when Spotify integration is not enabled.
        guard spotifyConnected else {
            let previousState = isYouTubeLiked(videoId: videoId)
            let target = !previousState
            if target {
                clearDislike(videoId: videoId)
            }
            applyOptimisticState(videoId: videoId, yt: target, sp: false)

            do {
                if target {
                    try await SyncBridge.mutations.likeSong(videoId: videoId)
                } else {
                    try await SyncBridge.mutations.unlikeSong(videoId: videoId)
                }
                await refresh()
                postSideEffects(for: song, liked: target)
            } catch {
                await refresh()
                Log.sync.error("toggleLike (YT-only) failed for videoId=\(videoId): \(error)")
            }
            return
        }

        let yt = isYouTubeLiked(videoId: videoId)
        let sp = isSpotifyLiked(videoId: videoId)

        // 1. None liked -> like in both YouTube Music and Spotify
        // 2. Half liked -> like only the missing service
        // 3. Full liked -> unlike in both YouTube Music and Spotify
        let wantYouTubeLiked: Bool
        let wantSpotifyLiked: Bool

        if !yt && !sp {
            wantYouTubeLiked = true
            wantSpotifyLiked = true
        } else if !yt && sp {
            wantYouTubeLiked = true
            wantSpotifyLiked = sp
        } else if yt && !sp {
            wantYouTubeLiked = yt
            wantSpotifyLiked = true
        } else {
            wantYouTubeLiked = false
            wantSpotifyLiked = false
        }

        if wantYouTubeLiked {
            clearDislike(videoId: videoId)
        }
        applyOptimisticState(videoId: videoId, yt: wantYouTubeLiked, sp: wantSpotifyLiked)

        let ytChanged = (wantYouTubeLiked != yt)
        let spChanged = (wantSpotifyLiked != sp)

        do {
            if ytChanged {
                if wantYouTubeLiked {
                    try await SyncBridge.mutations.likeSong(videoId: videoId)
                } else {
                    try await SyncBridge.mutations.unlikeSong(videoId: videoId)
                }
            }

            if spChanged {
                try await SpotifyLibraryService.shared.setTrackLiked(song: song, liked: wantSpotifyLiked)
            }

            await refresh()

            let anyLikedNow = wantYouTubeLiked || wantSpotifyLiked
            if anyLikedNow && (ytChanged || spChanged) {
                postSideEffects(for: song, liked: true)
            } else if !wantYouTubeLiked && !wantSpotifyLiked {
                postSideEffects(for: song, liked: false)
            }
        } catch {
            // Do not blindly roll back in memory if one side already mutated;
            // re-read ground truth from stores/remote.
            await refresh()
            Log.sync.error("toggleLike failed for videoId=\(videoId) yt=\(wantYouTubeLiked) sp=\(wantSpotifyLiked) error: \(error)")
        }
    }

    private func clearDislike(videoId: String) {
        var changed = false
        if youtubeDisliked.removeValue(forKey: videoId) != nil {
            changed = true
        }
        if let spId = videoIdToSpotifyId[videoId],
           let mappedYt = spotifyIdToYouTubeId[spId],
           youtubeDisliked.removeValue(forKey: mappedYt) != nil {
            changed = true
        }
        if changed {
            persistDislikes()
        }
    }

    private func loadPersistedDislikes() {
        let ids = UserDefaults.standard.stringArray(forKey: Self.dislikedIdsKey) ?? []
        var map: [String: Bool] = [:]
        for id in ids {
            map[id] = true
        }
        youtubeDisliked = map
    }

    private func persistDislikes() {
        let ids = youtubeDisliked.compactMap { $0.value ? $0.key : nil }
        UserDefaults.standard.set(ids, forKey: Self.dislikedIdsKey)
    }

    private func applyOptimisticState(videoId: String, yt: Bool, sp: Bool) {
        var nextYT = youtubeLiked
        nextYT[videoId] = yt
        if let spId = videoIdToSpotifyId[videoId], let mappedYt = spotifyIdToYouTubeId[spId] {
            nextYT[mappedYt] = yt
        }

        var nextSP = spotifyLiked
        nextSP[videoId] = sp
        if let spId = videoIdToSpotifyId[videoId] ?? SpotifyTrackEntity.spotifyTrackId(fromSynthetic: videoId) {
            nextSP[spId] = sp
            if let mappedYt = spotifyIdToYouTubeId[spId] {
                nextSP[mappedYt] = sp
            }
        }

        var nextCombined = liked
        nextCombined[videoId] = yt || sp

        youtubeLiked = nextYT
        spotifyLiked = nextSP
        liked = nextCombined
    }

    private func postSideEffects(for song: SongItem, liked: Bool) {
        if liked && SettingsStore.shared.autoDownloadOnLike {
            Task { await DownloadManager.shared.download(song: song) }
        }
        let artist = song.artists.map(\.name).joined(separator: ", ")
        let track = song.title
        if !artist.isEmpty, !track.isEmpty {
            Task { await LastFMIntegration.shared.handleLove(artist: artist, track: track, love: liked) }
        }
    }
}
