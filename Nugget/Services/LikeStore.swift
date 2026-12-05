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

    @Published private(set) var liked: [String: Bool] = [:]
    private var spotifyObserver: NSObjectProtocol?
    private var spotifyMatchObserver: NSObjectProtocol?

    private init() {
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

    func isLiked(videoId: String) -> Bool {
        liked[videoId] ?? false
    }

    func isLiked(song: SongItem) -> Bool {
        liked[song.videoId] ?? false
    }

    func refresh() async {
        var dict: [String: Bool] = [:]
        let songs = (try? await DatabaseService.shared.fetchAllLikedSongs()) ?? []
        for song in songs where song.liked {
            dict[song.id] = true
        }
        if SpotifyAccountStore.shared.isLoggedIn {
            let spotifyMap = (try? await SpotifyLibraryStore.shared.fetchLikedIdMap()) ?? [:]
            for (key, isLiked) in spotifyMap where isLiked {
                dict[key] = true
            }
        }
        liked = dict
    }

    func toggle(song: SongItem) async {
        let videoId = song.videoId
        let previousState = isLiked(videoId: videoId)
        let target = !previousState

        var updated = liked
        updated[videoId] = target
        liked = updated

        let spotifyConnected = SpotifyAccountStore.shared.isLoggedIn

        do {
            if target {
                try await SyncBridge.mutations.likeSong(videoId: videoId)
            } else {
                try await SyncBridge.mutations.unlikeSong(videoId: videoId)
            }

            if spotifyConnected {
                try await SpotifyLibraryService.shared.setTrackLiked(song: song, liked: target)
                await refresh()
            }

            if target, SettingsStore.shared.autoDownloadOnLike {
                await DownloadManager.shared.download(song: song)
            }
            let artist = song.artists.map(\.name).joined(separator: ", ")
            let track = song.title
            if !artist.isEmpty, !track.isEmpty {
                Task { await LastFMIntegration.shared.handleLove(artist: artist, track: track, love: target) }
            }
        } catch {
            var reverted = liked
            reverted[videoId] = previousState
            liked = reverted

            if spotifyConnected {
                try? await SpotifyLibraryService.shared.setTrackLiked(song: song, liked: previousState)
            }
            if previousState {
                try? await SyncBridge.mutations.likeSong(videoId: videoId)
            } else {
                try? await SyncBridge.mutations.unlikeSong(videoId: videoId)
            }
            await refresh()
            Log.sync.error("toggleLike failed for videoId=\(videoId) target=\(target) error: \(error) (\(error.localizedDescription))")
        }
    }
}
