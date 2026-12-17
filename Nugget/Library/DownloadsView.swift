//
//  DownloadsView.swift
//  Nugget
//

import SwiftUI

struct DownloadsView: View {
    @Environment(SettingsStore.self) private var settings
    @ObservedObject private var downloadManager = DownloadManager.shared
    @State private var pendingRoute: DetailRoute?
    @State private var showMoreSheet = false
    @State private var trackSort: LibrarySongSort = .timeAddedNewest
    @State private var playCounts: [String: Int] = [:]
    @State private var sortedSongs: [SongItem] = []
    @State private var totalDuration: Int = 0
    @State private var showNavigationTitle = false

    private var tracks: [DownloadedTrackEntity] { downloadManager.tracks }
    private var activeDownloads: [(videoId: String, progress: Double)] {
        downloadManager.activeDownloads
    }
    private var trackIdsSignature: String {
        tracks.map(\.id).joined(separator: ",")
    }

    var body: some View {
        Group {
            if !downloadManager.isLoaded {
                LoadingStateView("Loading downloads…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if tracks.isEmpty && activeDownloads.isEmpty {
                emptyView
            } else {
                contentView
            }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(
            showNavigationTitle || (tracks.isEmpty && activeDownloads.isEmpty)
                ? "Downloads"
                : ""
        )
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: { showMoreSheet = true }) {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel("More options")
            }
        }
        .refreshable { await downloadManager.reload() }
        .task {
            if !downloadManager.isLoaded {
                await downloadManager.reload()
            }
            recomputeSortedSongs()
        }
        .task(id: trackIdsSignature) {
            recomputeSortedSongs()
            do {
                playCounts = try await DatabaseService.shared.fetchPlayCounts(for: tracks.map(\.id))
                recomputeSortedSongs()
            } catch {
                Log.downloadManager.error("Failed to load downloaded track play counts: \(error)")
            }
        }
        .onChange(of: trackSort) {
            recomputeSortedSongs()
        }
        .detailRouteSheet(item: $pendingRoute)
    }

    private func recomputeSortedSongs() {
        let currentTracks = tracks
        totalDuration = currentTracks.reduce(0) { $0 + $1.duration }
        let items = currentTracks.map { SongItem(entity: $0) }
        sortedSongs = trackSort.sortedSongs(items, playCounts: playCounts)
    }

    private var emptyView: some View {
        ContentUnavailableView {
            Label("No Downloads Yet", systemImage: "arrow.down.circle")
        } description: {
            Text("Save songs for offline listening from the player menu, or enable auto-download when you like a track.")
        } actions: {
            NavigationLink {
                DownloadSettingsView()
            } label: {
                Text("Download Settings")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(settings.accentColor)
        }
        .miniPlayerTracksScroll()
    }

    private var contentView: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                header
                    .padding(.bottom, 8)

                if !sortedSongs.isEmpty {
                    sortControls
                }

                if !activeDownloads.isEmpty {
                    activeDownloadsSection
                }

                if !sortedSongs.isEmpty {
                    songRows
                }
            }
        }
        .onScrollGeometryChange(
            for: Bool.self,
            of: { $0.contentOffset.y > PlaylistBannerMetrics.height - 24 },
            action: { _, shouldShowTitle in
                if showNavigationTitle != shouldShowTitle {
                    showNavigationTitle = shouldShowTitle
                }
            }
        )
        .ignoresSafeArea(edges: .top)
        .scrollDisabled(!downloadManager.isLoaded)
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .miniPlayerTracksScroll()
    }

    private var sortControls: some View {
        HStack {
            Spacer()
            Picker("Sort", selection: $trackSort) {
                ForEach(LibrarySongSort.allCases) { sort in
                    Text(sort.displayName).tag(sort)
                }
            }
            .pickerStyle(.menu)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private var header: some View {
        PlaylistHeaderView(
            title: "Downloads",
            icon: "folder.fill",
            songCount: tracks.count,
            duration: totalDuration,
            accentColor: settings.accentColor,
            onDownload: { downloadManager.enqueueDownloads(songs: sortedSongs) },
            onPlay: playAll,
            onShuffle: shufflePlay
        )
        .sheet(isPresented: $showMoreSheet) {
            DownloadsMoreSheet(songs: sortedSongs)
        }
    }

    private var activeDownloadsSection: some View {
        VStack(spacing: 0) {
            SectionLabel(title: "Downloading", systemImage: "arrow.down.circle")
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            ForEach(activeDownloads, id: \.videoId) { item in
                ActiveDownloadRow(videoId: item.videoId, progress: item.progress)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 4)
            }
        }
        .padding(.bottom, 16)
    }

    @ViewBuilder
    private var songRows: some View {
        ForEach(Array(sortedSongs.enumerated()), id: \.element.videoId) { index, song in
            VStack(spacing: 0) {
                SongRowView(
                    song: song,
                    artSize: 48,
                    artRadius: 8,
                    onTap: { playSong(song) },
                    onNavigate: { pendingRoute = $0 }
                )

                if index < sortedSongs.count - 1 {
                    Divider()
                        .padding(.leading, 76)
                }
            }
        }
    }

    private func playAll() {
        let queue = sortedSongs
        guard !queue.isEmpty else { return }
        NowPlaying.shared.setQueue(queue, startIndex: 0)
        NowPlaying.shared.update(with: queue[0])
        Task { await playLocal(queue[0]) }
    }

    private func shufflePlay() {
        let queue = sortedSongs.shuffled()
        guard !queue.isEmpty else { return }
        NowPlaying.shared.setQueue(queue, startIndex: 0)
        NowPlaying.shared.update(with: queue[0])
        Task { await playLocal(queue[0]) }
    }

    private func playSong(_ song: SongItem) {
        let queue = sortedSongs
        if let index = queue.firstIndex(where: { $0.videoId == song.videoId }) {
            NowPlaying.shared.setQueue(queue, startIndex: index)
        } else {
            NowPlaying.shared.setQueue([song], startIndex: 0)
        }
        NowPlaying.shared.update(with: song)
        Task { await playLocal(song) }
    }

    private func playLocal(_ song: SongItem) async {
        guard let localURL = await downloadManager.localURL(for: song.videoId) else { return }
        let artists = song.artists
        let displayArtist = artists.map(\.name).joined(separator: ", ")
        await PlayerController.shared.play(
            url: localURL.absoluteString,
            title: song.title,
            artist: displayArtist,
            videoId: song.videoId,
            duration: TimeInterval(song.duration),
            artists: artists
        )
        await MainActor.run {
            NowPlaying.shared.updateVideoAvailability()
        }
    }
}
