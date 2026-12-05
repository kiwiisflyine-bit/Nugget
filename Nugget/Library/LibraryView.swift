//
//  LibraryView.swift
//  Nugget
//
//  Created on 05/07/2026.
//

import SwiftUI
import GRDB

struct LibraryView: View {
    @Environment(SettingsStore.self) private var settings
    @State private var artists: [ArtistEntity] = []
    @State private var playlists: [PlaylistEntity] = []
    @State private var albums: [AlbumEntity] = []
    @State private var podcasts: [PodcastEntity] = []
    @State private var spotifyPlaylists: [SpotifyPlaylistEntity] = []
    @State private var spotifyLikedCount = 0
    @State private var spotifyPlaylistSongCounts: [String: Int] = [:]
    @State private var likedSongCount = 0
    @State private var isLoading = true
    @State private var isReloadingContent = false
    @State private var pendingReloadContent = false
    @State private var selectedFilter: LibraryFilter?
    @State private var showCreateDialog = false
    @State private var playlistToDelete: PlaylistEntity?
    @State private var playlistSongCounts: [String: Int] = [:]

    @ObservedObject private var router = AppRouter.shared
    @ObservedObject private var downloadManager = DownloadManager.shared

    private let accountState = AccountSheetState.shared

    private var isSpotifyConnected: Bool {
        SpotifyAccountStore.shared.isLoggedIn
    }

    private var showSpotifyLikedSongs: Bool {
        isSpotifyConnected && settings.syncSongs
    }

    private var showSpotifyPlaylistsSection: Bool {
        isSpotifyConnected && settings.syncPlaylists && !spotifyPlaylists.isEmpty
    }

    private var autoPlaylists: [AutoPlaylistInfo] {
        var items: [AutoPlaylistInfo] = [
            AutoPlaylistInfo(
                id: "liked",
                title: "Liked Songs",
                icon: "heart.fill",
                subtitle: "\(likedSongCount) songs",
                route: .likedSongs
            ),
            AutoPlaylistInfo(
                id: "downloads",
                title: "Downloads",
                icon: "arrow.down.circle.fill",
                subtitle: downloadsSubtitle,
                route: nil,
                detailRoute: .downloads
            ),
            AutoPlaylistInfo(
                id: "top100",
                title: "My Top 100",
                icon: "trophy.fill",
                subtitle: "Top 100",
                route: .topSongs(limit: 100)
            )
        ]

        if showSpotifyLikedSongs {
            items.append(
                AutoPlaylistInfo(
                    id: "spotify_liked",
                    title: "Spotify Liked Songs",
                    icon: "heart.fill",
                    subtitle: "\(spotifyLikedCount) songs",
                    route: nil,
                    detailRoute: .spotifyLikedSongs
                )
            )
        }

        return items
    }

    private var downloadsSubtitle: String {
        downloadManager.persistedDownloadCount == 0
            ? "Offline"
            : "\(downloadManager.persistedDownloadCount) songs"
    }

    enum LibraryFilter: String, CaseIterable {
        case playlists = "Playlists"
        case albums = "Albums"
        case artists = "Artists"
        case podcasts = "Podcasts"
    }

    var body: some View {
        NavigationStack(path: $router.libraryPath) {
            mainContent
                .toolbar(.hidden, for: .navigationBar)
                .detailRouteDestinations()
                .overlay(alignment: .bottomTrailing) {
                    createPlaylistFAB
                }
        }
        .overlay {
            createPlaylistOverlay
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: showCreateDialog)
        .onReceive(NotificationCenter.default.publisher(for: .spotifyLibraryUpdated)) { _ in
            Task { await loadContent(onlyIfChanged: true) }
        }
        .task {
            await handleInitialTask()
        }
        .task(id: isLoading) {
            await preloadLibraryArtwork()
        }
        .refreshable {
            await syncLibraries(force: true)
            await loadContent(onlyIfChanged: false)
        }
        .destructiveConfirm(
            "Delete Playlist",
            isPresented: .init(
                get: { playlistToDelete != nil },
                set: { if !$0 { playlistToDelete = nil } }
            ),
            message: Text("Are you sure you want to delete \"\(playlistToDelete?.name ?? "")\"?"),
            confirmTitle: "Delete"
        ) {
            if let p = playlistToDelete {
                Task { await deletePlaylist(p) }
            }
        }
    }

    @ViewBuilder
    private var mainContent: some View {
        VStack(spacing: 0) {
            TabHeaderView(
                title: "Library",
                accountIsLoggedIn: accountState.isLoggedIn,
                accountImageUrl: accountState.accountImageUrl,
                onHistory: { router.libraryPath.append(DetailRoute.history) },
                onAccount: { router.libraryPath.append(DetailRoute.settings) }
            )

            Group {
                if isLoading {
                    librarySkeleton
                } else {
                    feedContent
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var createPlaylistFAB: some View {
        Button(action: { showCreateDialog = true }, label: {
            Image(systemName: "plus")
                .font(.title2.weight(.semibold))
                .foregroundColor(.white)
                .frame(width: 56, height: 56)
                .background(Circle().fill(settings.accentColor))
                .shadow(color: .black.opacity(0.3), radius: 6, y: 3)
        })
        .accessibilityLabel("Create playlist")
        .padding(.trailing, 20)
        .padding(.bottom, 20)
    }

    @ViewBuilder
    private var createPlaylistOverlay: some View {
        if showCreateDialog {
            CreatePlaylistDialog(
                isPresented: $showCreateDialog,
                onCreated: { await loadContent(onlyIfChanged: false) }
            )
            .transition(.scale(scale: 0.9).combined(with: .opacity))
        }
    }

    private func handleInitialTask() async {
        await loadContent(onlyIfChanged: false)
        await accountState.restoreSession()
        await accountState.fetchAccountInfo()
        Task {
            await syncLibraries(force: false)
            await loadContent(onlyIfChanged: true)
        }
    }

    private func preloadLibraryArtwork() async {
        guard !isLoading else { return }
        let rawUrls: [String?] = playlists.map(\.thumbnailUrl)
            + spotifyPlaylists.map(\.thumbnailUrl)
            + albums.map(\.thumbnailUrl)
            + artists.map(\.thumbnailUrl)
            + podcasts.map(\.thumbnailUrl)
        let urls: [URL] = rawUrls.compactMap { str in
            guard let str else { return nil }
            return URL(string: str)
        }
        await ImagePreloader.shared.preload(urls)
    }

    // MARK: - Filter Bar

    private var filterBar: some View {
        FilterChipBar(
            items: LibraryFilter.allCases,
            id: \.self,
            title: \.rawValue,
            isSelected: { selectedFilter == $0 },
            onTap: { filter in
                selectedFilter = selectedFilter == filter ? nil : filter
            }
        )
    }

    // MARK: - Feed Content

    @ViewBuilder
    private var feedContent: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                filterBar

                switch selectedFilter {
                case .playlists:
                    playlistsSection
                    if showSpotifyPlaylistsSection {
                        spotifyPlaylistsSection
                    }
                case .albums:
                    if !albums.isEmpty { albumsSection }
                case .artists:
                    if !artists.isEmpty { artistsSection }
                case .podcasts:
                    if !podcasts.isEmpty { podcastsSection }
                case nil:
                    playlistsSection
                    if showSpotifyPlaylistsSection {
                        spotifyPlaylistsSection
                    }
                    if !albums.isEmpty { albumsSection }
                    if !artists.isEmpty { artistsSection }
                    if !podcasts.isEmpty { podcastsSection }
                }
            }
        }
        .scrollIndicators(.automatic)
        .miniPlayerTracksScroll()
    }

    // MARK: - Playlists (Auto + User + Spotify)

    private var playlistsSection: some View {
        librarySection(title: "Playlists", count: playlists.count + autoPlaylists.count) {
            ForEach(autoPlaylists) { info in
                if let detailRoute = info.detailRoute {
                    NavigationLink(value: detailRoute) {
                        autoPlaylistCell(info: info)
                    }
                    .buttonStyle(.plain)
                } else if let route = info.route {
                    NavigationLink(value: DetailRoute.autoPlaylist(route)) {
                        autoPlaylistCell(info: info)
                    }
                    .buttonStyle(.plain)
                }
            }

            ForEach(playlists, id: \.id) { playlist in
                NavigationLink(value: DetailRoute.playlist(playlistId: playlist.id)) {
                    itemCell(
                        url: playlist.thumbnailUrl,
                        title: playlist.name,
                        subtitle: playlistSongCounts[playlist.id].map { "\($0) songs" }
                    )
                }
                .buttonStyle(.plain)
                .contextMenu {
                    if playlist.isEditable {
                        Button(role: .destructive) {
                            playlistToDelete = playlist
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
            }
        }
    }

    private var spotifyPlaylistsSection: some View {
        librarySection(title: "Spotify Playlists", count: spotifyPlaylists.count) {
            ForEach(spotifyPlaylists, id: \.id) { playlist in
                let count = spotifyPlaylistSongCounts[playlist.id] ?? playlist.remoteSongCount
                NavigationLink(value: DetailRoute.spotifyPlaylist(playlistId: playlist.id)) {
                    itemCell(
                        url: playlist.thumbnailUrl,
                        title: playlist.name,
                        subtitle: count.map { "\($0) songs" } ?? playlist.ownerName
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Artists

    private var artistsSection: some View {
        librarySection(title: "Artists", count: artists.count) {
            ForEach(artists, id: \.id) { artist in
                NavigationLink(value: DetailRoute.artist(browseId: artist.id)) {
                    artistCell(
                        url: artist.thumbnailUrl,
                        name: artist.name
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Albums

    private var albumsSection: some View {
        librarySection(title: "Albums", count: albums.count) {
            ForEach(albums, id: \.id) { album in
                NavigationLink(value: DetailRoute.album(browseId: album.id)) {
                    itemCell(
                        url: album.thumbnailUrl,
                        title: album.title,
                        subtitle: album.songCount > 0 ? "\(album.songCount) songs" : nil
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Podcasts

    private var podcastsSection: some View {
        librarySection(title: "Podcasts", count: podcasts.count) {
            ForEach(podcasts, id: \.id) { podcast in
                NavigationLink(value: DetailRoute.podcast(browseId: podcast.id)) {
                    itemCell(
                        url: podcast.thumbnailUrl,
                        title: podcast.name,
                        subtitle: nil
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Components (List Rows)

    private func librarySection<Content: View>(
        title: String,
        count: Int,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            sectionTitle(title, count: count)

            LazyVStack(spacing: 4) {
                content()
            }
            .padding(.horizontal, DesignTokens.screenHPadding)
        }
        .padding(.bottom, 20)
    }

    private func sectionTitle(_ title: String, count: Int? = nil) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(LocalizedStringKey(title))
                .font(.title3)
                .fontWeight(.bold)
            Spacer()
            if let count {
                Text("\(count)")
                    .font(.callout)
                    .fontWeight(.medium)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, DesignTokens.screenHPadding)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private func autoPlaylistCell(info: AutoPlaylistInfo) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(autoPlaylistGradient())
                    .frame(width: 56, height: 56)
                Image(systemName: info.icon)
                    .font(.title3)
                    .foregroundColor(.white)
                    .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
            }
            .shadow(color: .black.opacity(0.15), radius: 3, y: 1)

            VStack(alignment: .leading, spacing: 2) {
                Text(LocalizedStringKey(info.title))
                    .lineLimit(1)
                    .font(.body)
                if let subtitle = info.subtitle {
                    Text(LocalizedStringKey(subtitle))
                        .lineLimit(1)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    private func autoPlaylistGradient() -> LinearGradient {
        let accent = settings.accentColor
        return LinearGradient(
            colors: [accent.opacity(0.55), accent],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private func itemCell(url: String?, title: String, subtitle: String?) -> some View {
        HStack(spacing: 12) {
            AsyncImageView(url: url)
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .lineLimit(1)
                    .font(.body)
                if let subtitle {
                    Text(subtitle)
                        .lineLimit(1)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    private func artistCell(url: String?, name: String) -> some View {
        HStack(spacing: 12) {
            AsyncImageView(url: url)
                .frame(width: 56, height: 56)
                .clipShape(Circle())

            Text(name)
                .lineLimit(1)
                .font(.body)

            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    // MARK: - Loading Skeleton (List Rows)

    private var librarySkeleton: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ShimmerChips(count: 4, width: 88)

                ForEach(0..<2, id: \.self) { _ in
                    ShimmerSectionTitle(width: 130)
                        .padding(.top, 8)
                        .padding(.bottom, 4)

                    VStack(spacing: 10) {
                        ForEach(0..<5, id: \.self) { _ in
                            HStack(spacing: 12) {
                                ShimmerFill(radius: 8)
                                    .frame(width: 56, height: 56)
                                VStack(alignment: .leading, spacing: 6) {
                                    ShimmerBlock(width: 150, height: 15, radius: 4)
                                    ShimmerBlock(width: 85, height: 12, radius: 4)
                                }
                                Spacer()
                            }
                        }
                    }
                    .padding(.horizontal, DesignTokens.screenHPadding)
                    .padding(.bottom, 16)
                }
            }
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
    }

    // MARK: - Data Loading

    private func syncLibraries(force: Bool) async {
        if force {
            await SyncBridge.forceFullSync()
            if SpotifyAccountStore.shared.isLoggedIn {
                try? await SpotifyLibraryService.shared.forceFullSync()
            }
        } else {
            await SyncBridge.checkAndSyncIfStale()
            if SpotifyAccountStore.shared.isLoggedIn {
                await SpotifyLibraryService.shared.syncIfStale()
            }
        }
    }

    private func loadContent(onlyIfChanged: Bool = true) async {
        if isReloadingContent {
            pendingReloadContent = true
            return
        }
        isReloadingContent = true
        defer {
            isReloadingContent = false
            if pendingReloadContent {
                pendingReloadContent = false
                Task { await loadContent(onlyIfChanged: true) }
            }
        }

        do {
            async let artistsFetch = DatabaseService.shared.fetchAll(
                ArtistEntity.self,
                sql: "SELECT * FROM artist WHERE bookmarked_at IS NOT NULL ORDER BY name LIMIT 50"
            )
            async let playlistsFetch = DatabaseService.shared.fetchAll(
                PlaylistEntity.self,
                sql: "SELECT * FROM playlist WHERE bookmarked_at IS NOT NULL ORDER BY name LIMIT 50"
            )
            async let albumsFetch = DatabaseService.shared.fetchAllAlbums()
            async let podcastsFetch = DatabaseService.shared.fetchAllPodcasts()
            async let countFetch = DatabaseService.shared.fetchAllLikedSongCount()

            let fetchedArtists = try await artistsFetch
            let fetchedPlaylists = try await playlistsFetch
            let fetchedAlbums = try await albumsFetch
            let fetchedPodcasts = try await podcastsFetch
            let fetchedLikedCount = try await countFetch

            var fetchedSpPlaylists: [SpotifyPlaylistEntity] = []
            var fetchedSpLikedCount = 0
            var fetchedSpPlaylistCounts: [String: Int] = [:]

            if SpotifyAccountStore.shared.isLoggedIn {
                async let spPlaylistsFetch = SpotifyLibraryStore.shared.fetchPlaylists()
                async let spLikedCountFetch = SpotifyLibraryStore.shared.fetchLikedCount()
                async let spPlaylistCountsFetch = SpotifyLibraryStore.shared.fetchPlaylistTrackCounts()
                fetchedSpPlaylists = (try? await spPlaylistsFetch) ?? []
                fetchedSpLikedCount = (try? await spLikedCountFetch) ?? 0
                fetchedSpPlaylistCounts = (try? await spPlaylistCountsFetch) ?? [:]
            }

            let rows: [(String, Int)] = try await DatabaseService.shared.read { db in
                try Row.fetchAll(
                    db,
                    sql: "SELECT playlist_id, COUNT(*) as cnt "
                        + "FROM playlist_song_map "
                        + "WHERE EXISTS (SELECT 1 FROM song WHERE id = song_id) "
                        + "GROUP BY playlist_id"
                )
                .map { ($0["playlist_id"] as String, $0["cnt"] as Int) }
            }
            let fetchedPlaylistCounts = Dictionary(uniqueKeysWithValues: rows)

            if !onlyIfChanged || fetchedArtists.map(\.id) != artists.map(\.id) {
                artists = fetchedArtists
            }
            if !onlyIfChanged || fetchedPlaylists.map(\.id) != playlists.map(\.id) {
                playlists = fetchedPlaylists
            }
            if !onlyIfChanged || fetchedAlbums.map(\.id) != albums.map(\.id) {
                albums = fetchedAlbums
            }
            if !onlyIfChanged || fetchedPodcasts.map(\.id) != podcasts.map(\.id) {
                podcasts = fetchedPodcasts
            }
            if fetchedLikedCount != likedSongCount {
                likedSongCount = fetchedLikedCount
            }
            if !onlyIfChanged || fetchedSpPlaylists.map(\.id) != spotifyPlaylists.map(\.id) {
                spotifyPlaylists = fetchedSpPlaylists
            }
            if fetchedSpLikedCount != spotifyLikedCount {
                spotifyLikedCount = fetchedSpLikedCount
            }
            if fetchedSpPlaylistCounts != spotifyPlaylistSongCounts {
                spotifyPlaylistSongCounts = fetchedSpPlaylistCounts
            }
            if fetchedPlaylistCounts != playlistSongCounts {
                playlistSongCounts = fetchedPlaylistCounts
            }

            isLoading = false
        } catch {
            Log.libraryView.error("Failed to load: \(error)")
            isLoading = false
        }
    }

    private func deletePlaylist(_ playlist: PlaylistEntity) async {
        do {
            try await SyncBridge.mutations.deletePlaylist(playlistId: playlist.id)
            await loadContent(onlyIfChanged: false)
        } catch {
            Log.libraryView.error("Failed to delete playlist: \(error)")
        }
    }
}

// MARK: - Create Playlist Dialog

struct CreatePlaylistDialog: View {
    @Environment(SettingsStore.self) private var settings
    @Binding var isPresented: Bool
    let onCreated: () async -> Void

    @State private var name = ""
    @State private var syncWithYouTube = false
    @State private var isCreating = false
    @State private var error: Error?
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            Text("New Playlist")
                .font(.title3)
                .fontWeight(.bold)
                .padding(.top, 24)
                .padding(.bottom, 20)

            TextField("Playlist name", text: $name)
                .font(.body)
                .focused($isFocused)
                .padding(.horizontal, DesignTokens.screenHPadding)
                .padding(.vertical, 12)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(.systemGray6))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(isFocused ? settings.accentColor : Color(.systemGray4), lineWidth: 1)
                )
                .autocorrectionDisabled()
                .padding(.horizontal, 24)
                .padding(.bottom, 20)

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sync playlist")
                        .font(.subheadline)
                        .fontWeight(.medium)
                    Text("Syncs with your YouTube Music account. This cannot be changed later.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .lineLimit(2)
                }

                Spacer(minLength: 12)

                Toggle("", isOn: $syncWithYouTube)
                    .labelsHidden()
                    .tint(settings.accentColor)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 20)

            if let error {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.caption)
                    Text(error.localizedDescription)
                        .font(.caption)
                }
                .foregroundColor(.red)
                .padding(.horizontal, 24)
                .padding(.bottom, 12)
            }

            Divider()
                .padding(.bottom, 4)

            HStack(spacing: 12) {
                Button(action: { isPresented = false }, label: {
                    Text("Cancel")
                        .font(.body.weight(.medium))
                        .foregroundColor(.primary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(.systemGray6))
                        )
                })
                .buttonStyle(.plain)

                Button(action: {
                    guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                    Task {
                        isCreating = true
                        do {
                            try await createPlaylist()
                            await onCreated()
                            isPresented = false
                        } catch {
                            self.error = error
                        }
                        isCreating = false
                    }
                }, label: {
                    HStack(spacing: 6) {
                        if isCreating {
                            ProgressView()
                                .tint(.white)
                                .scaleEffect(0.8)
                        }
                        Text("Create")
                            .font(.body.weight(.semibold))
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(name.trimmingCharacters(in: .whitespaces).isEmpty ? settings.accentColor.opacity(0.4) : settings.accentColor)
                    )
                })
                .buttonStyle(.plain)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || isCreating)
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 20)
        }
        .frame(width: 320)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color(.systemBackground))
        )
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(0.15), radius: 30, y: 10)
        .onTapGesture { }
        .onAppear { isFocused = true }
    }

    private func createPlaylist() async throws {
        let title = name.trimmingCharacters(in: .whitespaces)
        if syncWithYouTube {
            _ = try await SyncBridge.mutations.createPlaylist(title: title)
        } else {
            let id = UUID().uuidString
            let entity = PlaylistEntity(
                id: id,
                browseId: nil,
                name: title,
                thumbnailUrl: nil,
                isEditable: true,
                bookmarkedAt: Date(),
                remoteSongCount: 0
            )
            try await DatabaseService.shared.insert(entity)
        }
    }
}

// MARK: - AutoPlaylist Info

struct AutoPlaylistInfo: Identifiable {
    let id: String
    let title: String
    let icon: String
    let subtitle: String?
    let route: AutoPlaylistRoute?
    var detailRoute: DetailRoute?
}
