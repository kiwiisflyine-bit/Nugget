//
//  SpotifyHomeService.swift
//  Nugget
//
//  Builds the supplementary Spotify Home sections when connected:
//  - Liked from Spotify
//  - Trending from Spotify
//  - Playlists from Spotify
//

import Foundation

actor SpotifyHomeService {
    static let shared = SpotifyHomeService()

    private init() {}

    func buildSupplementarySections(facet: String? = nil) async -> [HomeSection] {
        guard SpotifyAccountStore.shared.isLoggedIn else { return [] }

        async let likedTracks = (try? SpotifyLibraryStore.shared.fetchLikedTracks(sort: .recentlyAdded)) ?? []
        async let userPlaylists = (try? SpotifyLibraryStore.shared.fetchPlaylists(limit: 20)) ?? []
        async let restBrowse = SpotifyLibraryService.shared.fetchRESTBrowseSections(limit: 12)
        async let homeJson = SpotifyLibraryService.shared.fetchHomeQuery(facet: facet)

        var sections: [HomeSection] = []

        // 1. Liked from Spotify (shuffled liked tracks)
        let shuffledLiked = await likedTracks.shuffled()
        if !shuffledLiked.isEmpty {
            let items = shuffledLiked.prefix(20).map { YTItem.song($0.toSongItem()) }
            sections.append(.similarRecommendation(items: items, title: "Liked from Spotify"))
        }

        // 2. Trending from Spotify (top tracks, featured playlists, or trending Pathfinder home items)
        let rest = await restBrowse
        var trendingItems: [YTItem] = []
        var seenTrendingIds = Set<String>()

        for track in rest.topTracks.shuffled().prefix(10) {
            let songItem = track.toSongItem()
            if seenTrendingIds.insert("song:\(songItem.videoId)").inserted {
                trendingItems.append(.song(songItem))
            }
        }
        for playlist in rest.playlists.shuffled().prefix(8) {
            let pid = "spotify:playlist:\(playlist.id)"
            if seenTrendingIds.insert("playlist:\(pid)").inserted {
                trendingItems.append(.playlist(PlaylistItem(
                    id: pid,
                    title: playlist.name,
                    author: playlist.ownerName,
                    thumbnailUrl: playlist.thumbnailUrl,
                    songCount: playlist.remoteSongCount
                )))
            }
        }
        if trendingItems.isEmpty, let json = await homeJson {
            let parsed = parseTrendingFallback(from: json)
            for item in parsed {
                let key = itemKey(item)
                if seenTrendingIds.insert(key).inserted {
                    trendingItems.append(item)
                }
            }
        }
        if !trendingItems.isEmpty {
            sections.append(.similarRecommendation(items: trendingItems, title: "Trending from Spotify"))
        }

        // 3. Playlists from Spotify
        let playlists = await userPlaylists
        if !playlists.isEmpty {
            let items: [YTItem] = playlists.map {
                .playlist(PlaylistItem(
                    id: "spotify:playlist:\($0.id)",
                    title: $0.name,
                    author: $0.ownerName,
                    thumbnailUrl: $0.thumbnailUrl,
                    songCount: $0.remoteSongCount
                ))
            }
            sections.append(.similarRecommendation(items: items, title: "Playlists from Spotify"))
        }

        return sections
    }

    private func itemKey(_ item: YTItem) -> String {
        switch item {
        case .song(let s): return "song:\(s.videoId)"
        case .album(let a): return "album:\(a.browseId)"
        case .artist(let ar): return "artist:\(ar.browseId)"
        case .playlist(let p): return "playlist:\(p.id)"
        case .podcast(let pod): return "podcast:\(pod.browseId)"
        case .episode(let ep): return "episode:\(ep.videoId)"
        }
    }

    private func parseTrendingFallback(from json: [String: Any]) -> [YTItem] {
        guard let data = json["data"] as? [String: Any],
              let home = data["home"] as? [String: Any],
              let sectionItems = ((home["sectionContainer"] as? [String: Any])?["sections"] as? [String: Any])?["items"] as? [[String: Any]]
        else { return [] }

        var items: [YTItem] = []
        for section in sectionItems.prefix(3) {
            let rawItems = ((section["sectionItems"] as? [String: Any])?["items"] as? [[String: Any]]) ?? []
            for entry in rawItems.prefix(6) {
                let content = (entry["content"] as? [String: Any])
                    ?? (entry["item"] as? [String: Any])
                    ?? (entry["itemV2"] as? [String: Any])
                    ?? entry
                let itemData = (content["data"] as? [String: Any]) ?? content
                let uri = (entry["uri"] as? String)
                    ?? (content["uri"] as? String)
                    ?? (itemData["uri"] as? String)
                    ?? ""
                if uri.hasPrefix("spotify:playlist:") {
                    let name = (itemData["name"] as? String) ?? "Playlist"
                    let owner = ((itemData["ownerV2"] as? [String: Any])?["data"] as? [String: Any])?["name"] as? String
                    let imgItems = ((itemData["images"] as? [String: Any])?["items"] as? [[String: Any]]) ?? []
                    let thumb = bestImageURL(fromSources: imgItems.first?["sources"] as? [[String: Any]])
                    items.append(.playlist(PlaylistItem(id: uri, title: name, author: owner, thumbnailUrl: thumb)))
                } else if uri.hasPrefix("spotify:track:"),
                          let id = uri.split(separator: ":").last.map(String.init),
                          let name = itemData["name"] as? String {
                    let artistNames = ((itemData["artists"] as? [String: Any])?["items"] as? [[String: Any]] ?? [])
                        .compactMap { ($0["profile"] as? [String: Any])?["name"] as? String ?? ($0["name"] as? String) }
                    let ms = ((itemData["duration"] as? [String: Any])?["totalMilliseconds"] as? NSNumber)?.intValue ?? 0
                    let album = itemData["albumOfTrack"] as? [String: Any]
                    let thumb = bestImageURL(fromSources: (album?["coverArt"] as? [String: Any])?["sources"] as? [[String: Any]])
                    let track = SpotifyTrackEntity(
                        id: id,
                        uri: uri,
                        title: name,
                        artistName: artistNames.isEmpty ? "Unknown Artist" : artistNames.joined(separator: ", "),
                        albumName: album?["name"] as? String,
                        albumId: (album?["uri"] as? String)?.split(separator: ":").last.map(String.init),
                        duration: max(0, ms / 1000),
                        thumbnailUrl: thumb,
                        isExplicit: false,
                        liked: false,
                        likedPosition: nil,
                        youtubeVideoId: nil,
                        updatedAt: Date()
                    )
                    items.append(.song(track.toSongItem()))
                }
            }
        }
        return items
    }

    private func bestImageURL(fromSources sources: [[String: Any]]?) -> String? {
        guard let sources, !sources.isEmpty else { return nil }
        return sources.compactMap { src -> (String, Int)? in
            guard let url = src["url"] as? String, !url.isEmpty else { return nil }
            let width = (src["width"] as? NSNumber)?.intValue ?? 0
            return (url, width)
        }.max(by: { $0.1 < $1.1 })?.0
    }
}
