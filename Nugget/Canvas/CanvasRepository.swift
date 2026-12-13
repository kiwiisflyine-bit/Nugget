//
//  CanvasRepository.swift
//  Nugget
//
//
//

import Foundation
import Network

/// Serialised canvas lookups with short-lived negative caching and no caching of transient failures.
actor CanvasRepository {
    static let shared = CanvasRepository()

    private static let cacheSize = 64
    private static let negativeCacheTTL: TimeInterval = 10 * 60

    private struct Entry {
        let clip: CanvasClip?
        let withAlbum: Bool
        let cachedAt: Date

        var isExpired: Bool {
            guard clip == nil else { return false }
            return Date().timeIntervalSince(cachedAt) >= CanvasRepository.negativeCacheTTL
        }

        func reusable(nowWithAlbum: Bool) -> Bool {
            guard !isExpired else { return false }
            return clip != nil || withAlbum || !nowWithAlbum
        }
    }

    private var cache: [String: Entry] = [:]
    private var keyOrder: [String] = []
    private var inFlight: [String: Task<CanvasLookupResult, Never>] = [:]

    /// The canvas for the playing track, or nil. Never throws.
    func canvasFor(
        videoId: String,
        title: String,
        artist: String,
        album: String?,
        forceRefresh: Bool = false
    ) async -> CanvasClip? {
        let cleanTitle = CanvasText.cleanedTrack(title)
        let cleanArtist = CanvasText.cleanedTrack(artist)
        guard !cleanTitle.isEmpty, !cleanArtist.isEmpty else { return nil }
        guard await CanvasConnectivity.shared.allowsLookup() else { return cachedClip(videoId: videoId) }

        let key = cacheKey(videoId: videoId)
        if !forceRefresh, let entry = cache[key], entry.reusable(nowWithAlbum: album != nil) {
            return entry.clip
        }
        if forceRefresh {
            cache.removeValue(forKey: key)
            keyOrder.removeAll { \$0 == key }
        }

        let lookup: Task<CanvasLookupResult, Never>
        if let existing = inFlight[key] {
            lookup = existing
        } else {
            lookup = Task {
                await SpotifyCanvas.searchOutcome(title: cleanTitle, artist: cleanArtist, album: album)
            }
            inFlight[key] = lookup
        }

        let result = await lookup.value
        inFlight[key] = nil

        switch result {
        case .transientFailure:
            // Do not cache transient failures; return any still-valid cached clip if present.
            return cachedClip(videoId: videoId)
        case .notFound:
            store(key: key, entry: Entry(clip: nil, withAlbum: album != nil, cachedAt: Date()))
            return nil
        case let .found(clip):
            let accepted = SpotifyCanvas.isMatch(
                gotName: clip.title,
                gotArtists: CanvasText.splitArtists(clip.artist),
                wantName: cleanTitle,
                wantArtist: cleanArtist
            )
            let settled = accepted ? clip : nil
            store(key: key, entry: Entry(clip: settled, withAlbum: album != nil, cachedAt: Date()))
            return settled
        }
    }

    func cachedClip(videoId: String) -> CanvasClip? {
        let key = cacheKey(videoId: videoId)
        guard let entry = cache[key], !entry.isExpired else { return nil }
        return entry.clip
    }

    func invalidate(videoId: String) {
        let key = cacheKey(videoId: videoId)
        cache.removeValue(forKey: key)
        keyOrder.removeAll { \$0 == key }
    }

    func clear() {
        cache = [:]
        keyOrder = []
    }

    private func cacheKey(videoId: String) -> String {
        "song|\(videoId)"
    }

    private func store(key: String, entry: Entry) {
        cache[key] = entry
        keyOrder.removeAll { \$0 == key }
        keyOrder.append(key)
        while keyOrder.count > Self.cacheSize, let eldest = keyOrder.first {
            keyOrder.removeFirst()
            cache.removeValue(forKey: eldest)
        }
    }
}

// MARK: - Prefetch

enum CanvasPrefetch {
    static func request(videoId: String, title: String, artist: String, album: String?) {
        Task {
            guard let clip = await CanvasRepository.shared.canvasFor(
                videoId: videoId, title: title, artist: artist, album: album
            ) else { return }
            await MainActor.run {
                guard NowPlaying.shared.videoId == videoId, SettingsStore.shared.canvasEnabled else { return }
                CanvasPlayerPreloader.shared.preload(url: clip.url)
            }
        }
    }
}

// MARK: - Connectivity guard

actor CanvasConnectivity {
    static let shared = CanvasConnectivity()

    private let monitor = NWPathMonitor()
    private var isExpensive = false

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            Task { await self?.setExpensive(path.isExpensive) }
        }
        monitor.start(queue: DispatchQueue(label: "app.nugget.canvasConnectivity"))
    }

    func allowsLookup() async -> Bool {
        if SettingsStore.shared.canvasOverCellular { return true }
        return !isExpensive
    }

    private func setExpensive(_ value: Bool) {
        isExpensive = value
    }
}
