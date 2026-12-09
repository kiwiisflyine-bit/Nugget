//
// SearchViewModel.swift
// Nugget
//
// Created on 03/07/2026.
//

import Foundation
import SwiftUI

enum SearchSort: String, CaseIterable {
    case relevant
    case date
    case recent
    case rating

    var title: String {
        switch self {
        case .relevant: "Most Relevant"
        case .date: "Date Released"
        case .recent: "Recently Played"
        case .rating: "Rating"
        }
    }
}

@MainActor
@Observable
final class SearchViewModel {
    enum Phase {
        case idle
        case loading
        case results
        case noResults
        case failed
    }

    private(set) var phase: Phase = .idle
    var fieldText = "" {
        didSet {
            guard fieldText != oldValue else { return }
            handleFieldTextChange()
        }
    }

    private(set) var submittedQuery = ""
    private(set) var results: [SearchSection] = []

    var expandedSection: SearchSection?
    private(set) var expandedItems: [YTItem] = []
    private(set) var expandedContinuation: String?
    private(set) var isLoadingMoreSection = false

    var localSongs: [SongEntity] = []
    var localArtists: [ArtistEntity] = []
    var localAlbums: [AlbumEntity] = []
    var localPlaylists: [PlaylistEntity] = []

    var localSpotifySongs: [SongItem] = []
    var localSpotifyArtists: [ArtistItem] = []
    var localSpotifyAlbums: [AlbumItem] = []
    var localSpotifyPlaylists: [PlaylistItem] = []

    var selectedSectionFilter: String?
    var isShowingLibrary = false

    var sort: SearchSort {
        didSet {
            guard sort != oldValue else { return }
            UserDefaults.standard.set(sort.rawValue, forKey: Self.sortKey)

            if sort == .recent {
                preloadRecencyMap()
            }
        }
    }

    private(set) var heroArtist: ArtistItem?
    private(set) var heroSongs: [SongItem] = []

    private static var sharedRecencyMap: [String: Date]?
    private static var recencyFetchInFlight = false

    private var recencyMap: [String: Date]? {
        get { Self.sharedRecencyMap }
        set { Self.sharedRecencyMap = newValue }
    }

    var error: Error?
    var searchHistory: [SearchHistoryEntity] = []

    private var fetchTask: Task<Void, Never>?
    private var sectionTask: Task<Void, Never>?

    private static let historyKey = "Search.history"
    private static let historyNewestFirstKey = "Search.historyNewestFirst"
    private static let sortKey = "Search.sort"
    private static let maxHistoryEntries = 20

    init() {
        let raw = UserDefaults.standard.string(forKey: Self.sortKey)
        sort = SearchSort(rawValue: raw ?? "") ?? .relevant
        loadSearchHistory()

        if sort == .recent {
            preloadRecencyMap()
        }
    }

    static let displayOrder = [
        "Top result",
        "Songs",
        "Albums",
        "Artists",
        "Videos",
        "Playlists",
        "Podcasts",
        "Episodes"
    ]

    var availableFilters: [String] {
        var filters = ["Library"]
        let titles = Set(results.map(\.title))
        filters.append(
            contentsOf: Self.displayOrder.filter {
                titles.contains($0)
            }
        )
        return filters
    }

    var displaySections: [SearchSection] {
        let ordered =
            Self.displayOrder.compactMap { title in
                results.first { $0.title == title }
            }
            + results.filter {
                !Self.displayOrder.contains($0.title)
            }

        return ordered.map { section in
            SearchSection(
                title: section.title,
                items: sortedItems(section),
                continuation: section.continuation,
                categoryParams: section.categoryParams
            )
        }
    }

    var filteredResults: [SearchSection] {
        if isShowingLibrary {
            return librarySections
        }

        guard let filter = selectedSectionFilter else {
            return displaySections
        }

        return displaySections.filter {
            $0.title == filter
        }
    }

    private var librarySections: [SearchSection] {
        var sections: [SearchSection] = []

        if !localSongs.isEmpty {
            sections.append(
                SearchSection(
                    title: "Songs",
                    items: localSongs
                        .toSongItems()
                        .map(YTItem.song)
                )
            )
        }

        if !localAlbums.isEmpty {
            sections.append(
                SearchSection(
                    title: "Albums",
                    items: localAlbums.map {
                        YTItem.album(AlbumItem(entity: $0))
                    }
                )
            )
        }

        if !localArtists.isEmpty {
            sections.append(
                SearchSection(
                    title: "Artists",
                    items: localArtists.map {
                        YTItem.artist(ArtistItem(entity: $0))
                    }
                )
            )
        }

        if !localPlaylists.isEmpty {
            sections.append(
                SearchSection(
                    title: "Playlists",
                    items: localPlaylists.map {
                        YTItem.playlist(PlaylistItem(entity: $0))
                    }
                )
            )
        }

        if SpotifyAccountStore.shared.isLoggedIn {
            if !localSpotifySongs.isEmpty {
                sections.append(
                    SearchSection(
                        title: "Spotify Songs",
                        items: localSpotifySongs.map(YTItem.song)
                    )
                )
            }

            if !localSpotifyAlbums.isEmpty {
                sections.append(
                    SearchSection(
                        title: "Spotify Albums",
                        items: localSpotifyAlbums.map(YTItem.album)
                    )
                )
            }

            if !localSpotifyArtists.isEmpty {
                sections.append(
                    SearchSection(
                        title: "Spotify Artists",
                        items: localSpotifyArtists.map(YTItem.artist)
                    )
                )
            }

            if !localSpotifyPlaylists.isEmpty {
                sections.append(
                    SearchSection(
                        title: "Spotify Playlists",
                        items: localSpotifyPlaylists.map(YTItem.playlist)
                    )
                )
            }
        }

        return sections
    }

    func openSection(_ section: SearchSection) {
        sectionTask?.cancel()

        expandedSection = section
        expandedItems = sortedItems(section)
        expandedContinuation = section.continuation
        isLoadingMoreSection = false

        guard
            section.title != "Top result",
            let query = Optional(submittedQuery),
            !query.isEmpty
        else {
            return
        }

        let categoryParams = section.categoryParams
        let sectionTitle = section.title
        isLoadingMoreSection = true

        sectionTask = Task { [weak self] in
            guard let self else { return }

            defer {
                self.isLoadingMoreSection = false
            }

            do {
                let rawCategory = try await SearchService.shared.search(
                    query: query,
                    params: categoryParams
                )

                guard !Task.isCancelled else {
                    return
                }

                let parsedSections =
                    SearchParser.parseSearchResults(from: rawCategory)

                let matching =
                    parsedSections.first {
                        $0.title == sectionTitle
                    }
                    ?? parsedSections.first

                guard let matching else {
                    return
                }

                self.expandedItems = Self.mergeUnique(
                    existing: self.expandedItems,
                    incoming: matching.items
                )
                self.expandedContinuation =
                    matching.continuation
            } catch {
                guard !Self.isCancellation(error) else {
                    return
                }

                Log.search.error(
                    "Failed to expand section '\(sectionTitle)': \(error)"
                )
            }
        }
    }

    func loadMoreSectionResults() {
        guard
            let section = expandedSection,
            let continuation = expandedContinuation,
            !isLoadingMoreSection
        else {
            return
        }

        isLoadingMoreSection = true
        let query = submittedQuery
        let sectionTitle = section.title
        sectionTask?.cancel()

        sectionTask = Task { [weak self] in
            guard let self else { return }

            defer {
                self.isLoadingMoreSection = false
            }

            do {
                let rawContinuation =
                    try await SearchService.shared.search(
                        query: query,
                        continuation: continuation
                    )

                guard !Task.isCancelled else {
                    return
                }

                let page =
                    SearchParser.parseContinuationItems(
                        from: rawContinuation
                    )

                self.expandedItems = Self.mergeUnique(
                    existing: self.expandedItems,
                    incoming: page.items
                )
                self.expandedContinuation =
                    page.continuation
            } catch {
                guard !Self.isCancellation(error) else {
                    return
                }

                Log.search.error(
                    "Failed to load more '\(sectionTitle)': \(error)"
                )
            }
        }
    }

    func closeExpandedSection() {
        sectionTask?.cancel()
        expandedSection = nil
        expandedItems = []
        expandedContinuation = nil
        isLoadingMoreSection = false
    }

    private func sortedItems(_ section: SearchSection) -> [YTItem] {
        switch section.title {
        case "Songs", "Videos":
            return sortSongs(section.items)
        case "Albums":
            guard sort == .date else {
                return section.items
            }
            return stable(section.items) {
                year(of: $0) > year(of: $1)
            }
        default:
            return section.items
        }
    }

    private func sortSongs(_ items: [YTItem]) -> [YTItem] {
        switch sort {
        case .relevant:
            return items
        case .rating:
            return stable(items) {
                rating(of: $0) > rating(of: $1)
            }
        case .date:
            return stable(items) {
                year(of: $0) > year(of: $1)
            }
        case .recent:
            return stable(items) {
                recency(of: $0) > recency(of: $1)
            }
        }
    }

    private func stable(
        _ items: [YTItem],
        by areInIncreasingOrder: (YTItem, YTItem) -> Bool
    ) -> [YTItem] {
        items.enumerated()
            .sorted { lhs, rhs in
                if areInIncreasingOrder(lhs.element, rhs.element) {
                    return true
                }
                if areInIncreasingOrder(rhs.element, lhs.element) {
                    return false
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    private func rating(of item: YTItem) -> Int64 {
        switch item {
        case .song(let song):
            return song.viewCount ?? -1
        default:
            return -1
        }
    }

    private func year(of item: YTItem) -> Int {
        switch item {
        case .song(let song):
            return song.year ?? -1
        case .album(let album):
            return album.year ?? -1
        default:
            return -1
        }
    }

    private func recency(of item: YTItem) -> Date {
        guard
            let id = item.videoId,
            let map = recencyMap
        else {
            return .distantPast
        }

        return map[id] ?? .distantPast
    }

    private func preloadRecencyMap() {
        guard recencyMap == nil, !Self.recencyFetchInFlight else {
            return
        }

        Self.recencyFetchInFlight = true

        Task { [weak self] in
            defer {
                Self.recencyFetchInFlight = false
            }

            guard let entries =
                try? await DatabaseService.shared.fetchHistory(limit: 200)
            else {
                Log.search.error(
                    "Recency map failed: history fetch threw"
                )
                return
            }

            var map: [String: Date] = [:]

            for entry in entries {
                let id = entry.event.songId
                let date = entry.event.timestamp

                if let existing = map[id] {
                    map[id] = max(existing, date)
                } else {
                    map[id] = date
                }
            }

            self?.recencyMap = map
        }
    }

    func submit(_ text: String? = nil) {
        if let text {
            fieldText = text
        }

        let query =
            fieldText.trimmingCharacters(
                in: .whitespacesAndNewlines
            )

        guard !query.isEmpty else {
            return
        }

        Log.search.debug(
            "Submit query='\(query)' sort=\(sort.title)"
        )

        phase = .loading
        submittedQuery = query
        error = nil
        selectedSectionFilter = nil
        isShowingLibrary = false
        heroArtist = nil
        heroSongs = []
        closeExpandedSection()

        updateHistory(query: query)
        cancelTasks()

        fetchTask = Task { [weak self] in
            await self?.fetchResults(for: query)
        }
    }

    private func fetchResults(for query: String) async {
        do {
            async let localResults =
                try? SearchService.shared.localSearch(query: query)

            async let spotifyLocalMatch =
                SpotifyAccountStore.shared.isLoggedIn
                ? (try? await SpotifyLibraryStore.shared.searchLocal(query: query))
                : nil

            let searchRaw =
                try await SearchService.shared.search(query: query)

            guard query == submittedQuery else {
                return
            }

            if let local = await localResults {
                localSongs = local.songs
                localArtists = local.artists
                localAlbums = local.albums
                localPlaylists = local.playlists
            }

            if let spotifyLocal = await spotifyLocalMatch {
                localSpotifySongs =
                    spotifyLocal.tracks.toSongItems()

                localSpotifyAlbums = spotifyLocal.albums.map {
                    AlbumItem(
                        browseId: "spotify:album:\($0.id)",
                        title: $0.title,
                        artists: $0.artistName.map {
                            [YTArtist(name: $0, id: nil)]
                        } ?? [],
                        thumbnailUrl: $0.thumbnailUrl,
                        isExplicit: false
                    )
                }

                localSpotifyArtists = spotifyLocal.artists.map {
                    ArtistItem(
                        browseId: "spotify:artist:\($0.id)",
                        name: $0.name,
                        thumbnailUrl: $0.thumbnailUrl,
                        isSubscribed: false
                    )
                }

                localSpotifyPlaylists =
                    spotifyLocal.playlists.map {
                        PlaylistItem(
                            id: "spotify:playlist:\($0.id)",
                            title: $0.name,
                            author: $0.ownerName,
                            thumbnailUrl: $0.thumbnailUrl,
                            songCount: $0.remoteSongCount
                        )
                    }
            } else {
                localSpotifySongs = []
                localSpotifyAlbums = []
                localSpotifyArtists = []
                localSpotifyPlaylists = []
            }

            results =
                SearchParser.parseSearchResults(from: searchRaw)

            selectedSectionFilter = nil
            isShowingLibrary = false
            extractHero()

            let summary =
                results
                    .map {
                        "\($0.title):\($0.items.count)"
                    }
                    .joined(separator: ", ")

            Log.search.debug(
                "Results for '\(query)': [\(summary)] "
                + "hero=\(heroArtist?.name ?? "none") "
                + "heroSongs=\(heroSongs.count)"
            )

            phase =
                results.isEmpty && heroArtist == nil
                ? .noResults
                : .results
        } catch {
            guard query == submittedQuery else {
                return
            }

            guard !Self.isCancellation(error) else {
                return
            }

            Log.search.error("Submit failed: \(error)")
            self.error = error
            phase = .failed
        }
    }

    private func extractHero() {
        heroArtist = nil
        heroSongs = []

        guard let index = results.firstIndex(where: { section in
            if case .artist = section.items.first {
                return true
            }
            return false
        }) else {
            return
        }

        guard case .artist(let artist) =
            results[index].items.first
        else {
            return
        }

        heroArtist = artist
        heroSongs = results[index].items
            .dropFirst()
            .compactMap { item in
                if case .song(let song) = item {
                    return song
                }
                return nil
            }

        let remaining = results[index].items.filter { item in
            if case .artist = item {
                return false
            }

            if case .song(let song) = item {
                return !heroSongs.contains {
                    $0.videoId == song.videoId
                }
            }

            return true
        }

        if remaining.isEmpty {
            results.remove(at: index)
        } else {
            results[index].items = remaining
        }
    }

    private func handleFieldTextChange() {
        if phase == .loading {
            return
        }
        resetToIdle()
    }

    private func resetToIdle() {
        cancelTasks()
        closeExpandedSection()

        submittedQuery = ""
        results = []
        localSongs = []
        localArtists = []
        localAlbums = []
        localPlaylists = []
        localSpotifySongs = []
        localSpotifyArtists = []
        localSpotifyAlbums = []
        localSpotifyPlaylists = []
        selectedSectionFilter = nil
        isShowingLibrary = false
        heroArtist = nil
        heroSongs = []
        error = nil
        phase = .idle
    }

    func loadSearchHistory() {
        var queries =
            UserDefaults.standard.stringArray(
                forKey: Self.historyKey
            ) ?? []

        if !UserDefaults.standard.bool(
            forKey: Self.historyNewestFirstKey
        ) {
            queries.reverse()

            UserDefaults.standard.set(
                queries,
                forKey: Self.historyKey
            )

            UserDefaults.standard.set(
                true,
                forKey: Self.historyNewestFirstKey
            )
        }

        searchHistory = queries.map {
            SearchHistoryEntity(
                query: $0,
                timestamp: Date()
            )
        }
    }

    func clearSearchHistory() {
        searchHistory = []
        saveHistory()
    }

    func deleteSearchHistoryEntry(
        _ entry: SearchHistoryEntity
    ) {
        searchHistory.removeAll {
            $0.query == entry.query
        }
        saveHistory()
    }

    private func updateHistory(query: String) {
        guard SettingsStore.shared.trackSearchHistory else {
            return
        }

        var queries = searchHistory.map(\.query)

        if let index = queries.firstIndex(of: query) {
            queries.remove(at: index)
        }

        queries.insert(query, at: 0)

        if queries.count > Self.maxHistoryEntries {
            queries.removeLast()
        }

        UserDefaults.standard.set(
            queries,
            forKey: Self.historyKey
        )

        UserDefaults.standard.set(
            true,
            forKey: Self.historyNewestFirstKey
        )

        searchHistory = queries.map {
            SearchHistoryEntity(
                query: $0,
                timestamp: Date()
            )
        }
    }

    private func saveHistory() {
        UserDefaults.standard.set(
            searchHistory.map(\.query),
            forKey: Self.historyKey
        )
    }

    private static func mergeUnique(
        existing: [YTItem],
        incoming: [YTItem]
    ) -> [YTItem] {
        var seen = Set(existing.map(\.id))
        var merged = existing

        for item in incoming where !seen.contains(item.id) {
            seen.insert(item.id)
            merged.append(item)
        }

        return merged
    }

    private func cancelTasks() {
        fetchTask?.cancel()
        sectionTask?.cancel()
    }

    private static func isCancellation(
        _ error: Error
    ) -> Bool {
        (error as? URLError)?.code == .cancelled
        || error is CancellationError
    }
}
