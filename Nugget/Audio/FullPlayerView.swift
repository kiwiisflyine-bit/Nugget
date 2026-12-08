//
//  FullPlayerView.swift
//  Nugget
//
//

import SwiftUI
import UIKit

struct FullPlayerView: View {
    let onCollapse: () -> Void

    @Environment(SettingsStore.self) private var settings
    @Environment(\.colorScheme) private var environmentColorScheme
    @ObservedObject private var downloadManager = DownloadManager.shared
    private let player = PlayerController.shared
    @Bindable private var np = NowPlaying.shared
    @AppStorage("fullPlayer.audioBadgeHidden") private var isAudioBadgeHiddenByUser = false
    @State private var editingProgress: Float = 0
    @State private var isEditingSlider = false
    @State private var collapseOffset: CGFloat = 0
    @State private var queuePullOffset: CGFloat = 0
    @State private var subviewDismissOffset: CGFloat = 0

    @ObservedObject private var likeStore = LikeStore.shared
    private var isYouTubeLiked: Bool {
        guard let song = np.currentSong else { return false }
        return likeStore.isYouTubeLiked(videoId: song.videoId)
    }
    private var isSpotifyLiked: Bool {
        guard let song = np.currentSong else { return false }
        return likeStore.isSpotifyLiked(videoId: song.videoId)
    }

    @State private var showLyrics = false
    @State private var showQueue = false
    @State private var pendingRoute: DetailRoute?
    @State private var showSongMenu = false
    @State private var artworkDragOffset: CGFloat = 0
    @State private var swipeAxis: SwipeAxis?
    @State private var isCommittingSwipe = false
    @State private var neighborArtworkImage: UIImage?
    @State private var loadedNeighborVideoId: String?
    @State private var transitionArtworkFallback: UIImage?
    @State private var canvasDominantColors: [Color]?

    private enum SwipeAxis {
        case horizontal
        case vertical
    }

    private enum SwipeDirection {
        case next
        case previous
    }

    private var trimmedAlbumTitle: String? {
        let album = np.albumTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return album.isEmpty ? nil : album
    }

    private var topHeaderTitle: String {
        if np.isAlbumQueue, let album = trimmedAlbumTitle {
            return album
        }
        if let contextTitle = np.playbackContextTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !contextTitle.isEmpty {
            let lowerContext = contextTitle.lowercased()
            let lowerTitle = np.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if lowerContext == "\(lowerTitle) mix", let album = trimmedAlbumTitle {
                return album
            }
            return contextTitle
        }
        if let album = trimmedAlbumTitle {
            return album
        }
        if !np.title.isEmpty {
            return "\(np.title) mix"
        }
        return ""
    }

    private var currentTrackDownload: DownloadedTrackEntity? {
        guard let videoId = np.videoId else { return nil }
        return downloadManager.track(for: videoId)
    }

    private var isCurrentSongDownloaded: Bool {
        guard let videoId = np.videoId else { return false }
        return downloadManager.isDownloaded(videoId: videoId)
    }

    private var effectiveAudioBadge: String? {
        if let track = currentTrackDownload, let badge = track.audioBadgeText, !badge.isEmpty {
            return badge
        }
        if let badge = np.audioBadge, !badge.isEmpty {
            return badge
        }
        return nil
    }

    private var seekbarStatusText: String? {
        guard !isAudioBadgeHiddenByUser else { return nil }
        guard let badge = effectiveAudioBadge?.uppercased(), !badge.isEmpty else {
            return isCurrentSongDownloaded ? "SAVED" : nil
        }
        return isCurrentSongDownloaded ? "\(badge) | Saved" : badge
    }

    private var activeColorScheme: ColorScheme {
        settings.preferredColorScheme ?? environmentColorScheme
    }

    private var isLightTheme: Bool {
        !(np.isVideoMode && np.hasVideo) && activeColorScheme == .light
    }

    private var primaryForeground: Color {
        isLightTheme ? .black : .white
    }

    private var secondaryForeground: Color {
        isLightTheme ? Color.black.opacity(0.65) : Color.white.opacity(0.65)
    }

    private var mutedGreyText: Color {
        isLightTheme ? Color.black.opacity(0.45) : Color.white.opacity(0.45)
    }

    private var accentSeedColor: Color {
        (canvasDominantColors ?? np.dominantColors).first
            ?? Color(red: 0.22, green: 0.22, blue: 0.28)
    }

    private var tintedBackgroundGradient: LinearGradient {
        if activeColorScheme == .light {
            let base = Color(red: 0.96, green: 0.96, blue: 0.98)
            return LinearGradient(
                colors: [
                    accentSeedColor.opacity(0.32).blended(over: base),
                    base
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        } else {
            let base = Color(red: 0.07, green: 0.07, blue: 0.09)
            return LinearGradient(
                colors: [
                    accentSeedColor.opacity(0.48).blended(over: base),
                    base
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    private var blurOverlay: LinearGradient {
        let blur = min(max(settings.playerBlurIntensity, 0), 1)
        let seeThrough = min(max(settings.playerTransparentIntensity, 0), 1)
        let scrimFactor = (1.0 - seeThrough * 0.65) * (0.45 + blur * 0.45)

        if activeColorScheme == .light {
            return LinearGradient(
                colors: [
                    Color.white.opacity(min(0.92, 0.16 + scrimFactor * 0.45)),
                    Color.white.opacity(min(0.96, 0.24 + scrimFactor * 0.55))
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        } else {
            return LinearGradient(
                colors: [
                    Color.black.opacity(min(0.92, 0.20 + scrimFactor * 0.48)),
                    Color.black.opacity(min(0.96, 0.30 + scrimFactor * 0.58))
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    private var displayedCurrentArtwork: UIImage? {
        np.thumbnailUIImage ?? transitionArtworkFallback
    }

    private var artworkAspectRatio: CGFloat {
        guard let uiImage = displayedCurrentArtwork, uiImage.size.height > 0 else {
            return 1
        }
        let ratio = uiImage.size.width / uiImage.size.height
        return max(0.75, min(1.78, ratio))
    }

    private var canPullUpToQueue: Bool {
        !showLyrics && !(np.isVideoMode && np.hasVideo) && !showQueue
    }

    var body: some View {
        ZStack(alignment: .center) {
            GeometryReader { geometry in
                let horizontalPadding: CGFloat = geometry.size.width < 375 ? 24 : 32
                let isCompact = geometry.size.height < 700
                let maxCardHeight = min(
                    geometry.size.height * (isCompact ? 0.35 : 0.41),
                    368
                )

                ZStack(alignment: .center) {
                    playerBackground
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                        .ignoresSafeArea()

                    VStack(spacing: 0) {
                        topBar(horizontalPadding: horizontalPadding)
                            .padding(.top, 56)
                            .padding(.bottom, 4)

                        if showLyrics {
                            LyricsView(
                                showLyrics: $showLyrics,
                                dragDismissOffset: $subviewDismissOffset,
                                pendingRoute: $pendingRoute,
                                progressSlider: { progressSlider(horizontalPadding: horizontalPadding) }
                            )
                            .offset(y: subviewDismissOffset)
                        } else if np.isVideoMode && np.hasVideo {
                            musicVideoContent
                        } else if showQueue {
                            QueueView(
                                showQueue: $showQueue,
                                isShuffleOn: $np.isShuffleOn,
                                isRepeatOn: $np.isRepeatOn,
                                editingProgress: $editingProgress,
                                isEditingSlider: $isEditingSlider,
                                dragDismissOffset: $subviewDismissOffset,
                                onOpenLyrics: {
                                    withAnimation(.easeInOut(duration: 0.24)) {
                                        subviewDismissOffset = 0
                                        showQueue = false
                                        showLyrics = true
                                    }
                                },
                                pendingRoute: $pendingRoute,
                                progressSlider: { progressSlider(horizontalPadding: horizontalPadding) }
                            )
                            .offset(y: subviewDismissOffset)
                        } else {
                            Spacer(minLength: isCompact ? 1 : 4)

                            artworkPager(
                                maxHeight: maxCardHeight,
                                horizontalPadding: horizontalPadding,
                                pageWidth: geometry.size.width
                            )

                            Spacer(minLength: isCompact ? 8 : 14)

                            titleAndActionsRow
                                .padding(.horizontal, horizontalPadding)
                                .padding(.bottom, isCompact ? 8 : 12)

                            progressSlider(horizontalPadding: horizontalPadding)
                                .padding(.top, 2)
                                .padding(.bottom, isCompact ? 6 : 10)

                            PlaybackControlsRow(
                                isPlaying: np.isPlaying,
                                hasPrevious: np.hasPrevious,
                                hasNext: np.hasNext,
                                onPrevious: { np.playPrevious() },
                                onPlayPause: { player.togglePlayPause() },
                                onNext: { np.playNext() }
                            )
                            .foregroundStyle(primaryForeground)
                            .tint(primaryForeground)
                            .environment(\.colorScheme, activeColorScheme)
                            .animation(.easeInOut(duration: 0.16), value: np.isPlaying)
                            .scaleEffect(isCompact ? 0.94 : 1)
                            .padding(.bottom, isCompact ? 2 : 8)

                            SecondaryActionsRow(
                                showLyrics: $showLyrics,
                                isShuffleOn: $np.isShuffleOn
                            )
                            .foregroundStyle(secondaryForeground)
                            .tint(primaryForeground)
                            .environment(\.colorScheme, activeColorScheme)
                            .padding(.horizontal, horizontalPadding - 10)
                            .scaleEffect(isCompact ? 0.94 : 1)

                            Spacer(minLength: isCompact ? 4 : 8)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .offset(y: queuePullOffset)
                    .overlay(alignment: .bottom) {
                        if canPullUpToQueue {
                            bottomQueuePullZone(screenHeight: geometry.size.height)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(primaryForeground)
        .tint(primaryForeground)
        .environment(\.colorScheme, activeColorScheme)
        .toolbar(.hidden, for: .tabBar)
        .ignoresSafeArea()
        .offset(y: collapseOffset)
        .animation(swipeAxis == .vertical ? nil : .easeInOut(duration: 0.24), value: collapseOffset)
        .animation(.easeInOut(duration: 0.24), value: queuePullOffset)
        .animation(.easeInOut(duration: 0.24), value: subviewDismissOffset)
        .animation(.easeInOut(duration: 0.24), value: showQueue)
        .animation(.easeInOut(duration: 0.24), value: showLyrics)
        .simultaneousGesture(collapseDrag)
        .onChange(of: np.videoId) { _, _ in
            np.isVideoMode = false
            showLyrics = false
            showQueue = false
            queuePullOffset = 0
            subviewDismissOffset = 0
            loadedNeighborVideoId = nil
            neighborArtworkImage = nil
            np.preloadNeighborArtwork()
            preloadLyrics()
        }
        .onChange(of: np.thumbnailUIImage) { _, newImage in
            if newImage != nil {
                transitionArtworkFallback = nil
            }
        }
        .onChange(of: np.queueSongs.count) { _, _ in
            loadedNeighborVideoId = nil
            neighborArtworkImage = nil
            np.preloadNeighborArtwork()
            preloadLyrics()
        }
        .onChange(of: np.queueIndex) { _, _ in
            loadedNeighborVideoId = nil
            neighborArtworkImage = nil
            np.preloadNeighborArtwork()
        }
        .onChange(of: showQueue) { _, newValue in
            queuePullOffset = 0
            subviewDismissOffset = 0
            if newValue { np.preloadNeighborArtwork() }
        }
        .onChange(of: showLyrics) { _, _ in
            subviewDismissOffset = 0
        }
        .task { np.preloadNeighborArtwork() }
        .task(id: np.videoId) { preloadLyrics() }
        .sheet(isPresented: $showSongMenu) {
            if let song = np.currentSong {
                PlayerMenuSheet(song: song, onCollapseRequest: { onCollapse() })
            }
        }
        .background(
            Color.clear
                .detailRouteSheet(item: $pendingRoute)
        )
    }

    private func bottomQueuePullZone(screenHeight: CGFloat) -> some View {
        let bandHeight: CGFloat = 76
        return Color.clear
            .frame(height: bandHeight)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 10)
                    .onChanged { value in
                        guard value.translation.height < 0,
                              abs(value.translation.height) > abs(value.translation.width) else { return }
                        queuePullOffset = max(-screenHeight * 0.28, value.translation.height * 0.45)
                    }
                    .onEnded { value in
                        let isUpwardVertical = value.translation.height < 0 &&
                            abs(value.translation.height) > abs(value.translation.width)
                        let shouldOpenQueue = isUpwardVertical &&
                            (value.translation.height < -48 || value.predictedEndTranslation.height < -90)
                        withAnimation(.easeInOut(duration: 0.24)) {
                            queuePullOffset = 0
                            if shouldOpenQueue {
                                showQueue = true
                            }
                        }
                    }
            )
    }

    private func topBar(horizontalPadding: CGFloat) -> some View {
        HStack(spacing: 12) {
            Button {
                if showLyrics {
                    withAnimation(.easeInOut(duration: 0.24)) {
                        subviewDismissOffset = 0
                        showLyrics = false
                    }
                } else {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                        onCollapse()
                    }
                }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(primaryForeground)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showLyrics ? "Close lyrics" : "Collapse player")

            Text(topHeaderTitle)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(primaryForeground)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .center)

            if np.currentSong != nil {
                Button {
                    showSongMenu = true
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(primaryForeground)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(primaryForeground)
                .tint(primaryForeground)
                .environment(\.colorScheme, activeColorScheme)
                .accessibilityLabel("More options")
            } else {
                Color.clear
                    .frame(width: 44, height: 44)
            }
        }
        .padding(.horizontal, max(12, horizontalPadding - 12))
    }

    @ViewBuilder
    private var playerBackground: some View {
        if np.isVideoMode && np.hasVideo {
            Color.black
        } else {
            switch settings.playerBackgroundStyle {
            case .solid:
                activeColorScheme == .light ? Color.white : Color.black

            case .tinted:
                ZStack {
                    tintedBackgroundGradient
                    Circle()
                        .fill(accentSeedColor)
                        .frame(width: 420, height: 420)
                        .blur(radius: 120)
                        .opacity(activeColorScheme == .light ? 0.22 : 0.36)
                        .offset(y: -150)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .animation(.easeInOut(duration: 0.45), value: np.videoId)

            case .blur:
                let blurIntensity = min(max(settings.playerBlurIntensity, 0), 1)
                let transparentIntensity = min(max(settings.playerTransparentIntensity, 0), 1)
                ZStack {
                    Rectangle()
                        .fill(materialForBlurIntensity(blurIntensity))
                        .opacity(max(0.25, 1.0 - transparentIntensity * 0.55))
                    blurOverlay
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.25), value: blurIntensity)
                .animation(.easeInOut(duration: 0.25), value: transparentIntensity)
            }
        }
    }

    private func materialForBlurIntensity(_ intensity: Double) -> Material {
        switch intensity {
        case ..<0.34:
            return .ultraThinMaterial
        case ..<0.67:
            return .thinMaterial
        default:
            return .regularMaterial
        }
    }

    private var activeQueueIndex: Int {
        if let videoId = np.videoId,
           let idx = np.queueSongs.firstIndex(where: { $0.videoId == videoId }) {
            return idx
        }
        return np.queueIndex
    }

    private var prevQueueSong: SongItem? {
        let idx = activeQueueIndex - 1
        guard np.queueSongs.indices.contains(idx) else { return nil }
        return np.queueSongs[idx]
    }

    private var nextQueueSong: SongItem? {
        let idx = activeQueueIndex + 1
        guard np.queueSongs.indices.contains(idx) else { return nil }
        return np.queueSongs[idx]
    }

    private func ensureNeighborArtwork(for song: SongItem?) {
        guard let song else {
            loadedNeighborVideoId = nil
            neighborArtworkImage = nil
            return
        }

        if loadedNeighborVideoId == song.videoId, neighborArtworkImage != nil {
            return
        }

        let targetString: String? = {
            if let thumb = song.thumbnailUrl, !thumb.isEmpty {
                return ArtworkURLs.highRes(thumb) ?? thumb
            }
            return SpotifyTrackMatcher.isSyntheticId(song.videoId)
                ? nil
                : NowPlaying.artworkURL(for: song.videoId)
        }()

        guard let targetString, let url = URL(string: targetString) else {
            return
        }

        if let cached = ArtworkLoader.cachedImage(for: url) {
            loadedNeighborVideoId = song.videoId
            neighborArtworkImage = cached
            return
        }

        let targetVideoId = song.videoId
        Task {
            if let image = try? await ArtworkLoader.image(for: url) {
                await MainActor.run {
                    if neighborSongStillMatches(targetVideoId) {
                        loadedNeighborVideoId = targetVideoId
                        neighborArtworkImage = image
                    }
                }
            }
        }
    }

    private func neighborSongStillMatches(_ videoId: String) -> Bool {
        nextQueueSong?.videoId == videoId || prevQueueSong?.videoId == videoId
    }

    private func artworkSwipeGesture(pageWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .local)
            .onChanged { value in
                guard settings.artworkSwipeNavigation,
                      !isCommittingSwipe,
                      swipeAxis != .vertical else { return }

                if swipeAxis == nil {
                    let absDx = abs(value.translation.width)
                    let absDy = abs(value.translation.height)

                    if max(absDx, absDy) >= 10 {
                        swipeAxis = absDx > absDy ? .horizontal : .vertical
                    }
                }

                guard swipeAxis == .horizontal else { return }

                let dx = value.translation.width

                if dx < 0 {
                    if np.hasNext {
                        artworkDragOffset = max(-pageWidth, dx)
                        ensureNeighborArtwork(for: nextQueueSong)
                    } else {
                        artworkDragOffset = max(-24, dx * 0.2)
                    }
                } else if dx > 0 {
                    if np.hasPrevious {
                        artworkDragOffset = min(pageWidth, dx)
                        ensureNeighborArtwork(for: prevQueueSong)
                    } else {
                        artworkDragOffset = min(24, dx * 0.2)
                    }
                }
            }
            .onEnded { value in
                guard !isCommittingSwipe else { return }

                let lockedAxis = swipeAxis
                swipeAxis = nil

                guard settings.artworkSwipeNavigation,
                      lockedAxis == .horizontal else {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        artworkDragOffset = 0
                    }
                    return
                }

                let dx = artworkDragOffset != 0 ? artworkDragOffset : value.translation.width
                let predDx = value.predictedEndTranslation.width
                let halfReleaseThreshold = pageWidth * 0.45

                if np.hasNext && (dx <= -halfReleaseThreshold || predDx <= -pageWidth * 0.55) {
                    commitSwipe(to: .next, pageWidth: pageWidth)
                } else if np.hasPrevious && (dx >= halfReleaseThreshold || predDx >= pageWidth * 0.55) {
                    commitSwipe(to: .previous, pageWidth: pageWidth)
                } else {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        artworkDragOffset = 0
                    }
                }
            }
    }

    private func commitSwipe(to direction: SwipeDirection, pageWidth: CGFloat) {
        guard !isCommittingSwipe else { return }

        isCommittingSwipe = true
        let target: CGFloat = direction == .next ? -pageWidth : pageWidth
        let incomingFallback = neighborArtworkImage ?? np.thumbnailUIImage

        withAnimation(.easeInOut(duration: 0.22)) {
            artworkDragOffset = target
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.21) {
            var transaction = Transaction()
            transaction.disablesAnimations = true

            withTransaction(transaction) {
                if let incomingFallback {
                    transitionArtworkFallback = incomingFallback
                }
                artworkDragOffset = 0
            }

            switch direction {
            case .next:
                np.playNext()
            case .previous:
                np.playPrevious()
            }

            DispatchQueue.main.async {
                loadedNeighborVideoId = nil
                neighborArtworkImage = nil
                swipeAxis = nil
                isCommittingSwipe = false
            }
        }
    }

    private var collapseDrag: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                guard !showQueue,
                      !showLyrics,
                      !isCommittingSwipe,
                      swipeAxis != .horizontal else { return }

                let absDx = abs(value.translation.width)
                let absDy = abs(value.translation.height)

                if swipeAxis == nil && max(absDx, absDy) >= 12 {
                    swipeAxis = absDx > absDy ? .horizontal : .vertical
                }

                guard swipeAxis == .vertical,
                      value.translation.height > 0 else { return }

                collapseOffset = value.translation.height
            }
            .onEnded { value in
                defer {
                    collapseOffset = 0
                    if swipeAxis == .vertical {
                        swipeAxis = nil
                    }
                }

                guard !showQueue,
                      !showLyrics,
                      !isCommittingSwipe,
                      swipeAxis == .vertical else { return }

                if value.translation.height > 140 {
                    onCollapse()
                }
            }
    }

    private func preloadLyrics() {
        guard let id = np.videoId else { return }
        let upcoming = np.upcomingSongs(prefixLimit: 3).map(\.videoId)
        Task { await LyricsService.shared.preload(videoId: id, upcoming: upcoming) }
    }

    private var titleAndActionsRow: some View {
        HStack(alignment: .center, spacing: 14) {
            PlayerTitleBlock(
                title: np.title,
                artist: np.displayArtist,
                spacing: 4,
                titleFont: .title3.weight(.semibold),
                titleHeight: 28,
                titleColor: primaryForeground,
                artistColor: secondaryForeground,
                badge: nil,
                is256AAC: false,
                isDownloaded: false,
                showsBadge: false,
                placesBadgeOnTrailingEdge: false,
                resetKey: "\(np.videoId ?? "")-\(np.queueIndex)",
                onTitleTap: nil
            )
            .foregroundStyle(primaryForeground)
            .tint(primaryForeground)
            .environment(\.colorScheme, activeColorScheme)
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)

            PlayerLikeButton(
                isYouTubeLiked: isYouTubeLiked,
                isSpotifyLiked: isSpotifyLiked,
                isSpotifyEnabled: likeStore.isSpotifyIntegrationEnabled,
                activeColor: primaryForeground,
                inactiveColor: primaryForeground,
                fontSize: 26
            ) {
                guard let song = np.currentSong else { return }
                Task { await likeStore.toggle(song: song) }
            }
            .frame(width: 48, height: 48)
        }
    }

    private var musicVideoContent: some View {
        VStack(spacing: 0) {
            HStack {
                Button {
                    withAnimation(.easeInOut(duration: 0.24)) {
                        np.isVideoMode = false
                        showQueue = false
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.48), in: Circle())
                        .contentShape(Circle())
                }
                .accessibilityLabel("Return to artwork player")

                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 8)

            musicVideoStage

            QueueView(
                showQueue: $showQueue,
                isShuffleOn: $np.isShuffleOn,
                isRepeatOn: $np.isRepeatOn,
                editingProgress: $editingProgress,
                isEditingSlider: $isEditingSlider,
                dragDismissOffset: $subviewDismissOffset,
                onOpenLyrics: {
                    withAnimation(.easeInOut(duration: 0.24)) {
                        subviewDismissOffset = 0
                        np.isVideoMode = false
                        showQueue = false
                        showLyrics = true
                    }
                },
                pendingRoute: $pendingRoute,
                progressSlider: { progressSlider(horizontalPadding: 32) },
                isVideoMode: true
            )
            .frame(maxHeight: .infinity)
        }
    }

    private var musicVideoStage: some View {
        ZStack {
            VideoPlayerView()
            if !np.isVideoReady {
                artworkImage(displayedCurrentArtwork)
                    .transition(.opacity)
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .animation(.easeOut(duration: 0.18), value: np.isVideoReady)
    }

    private func artworkPager(
        maxHeight: CGFloat,
        horizontalPadding: CGFloat,
        pageWidth: CGFloat
    ) -> some View {
        let cardHeight = maxHeight

        return ZStack(alignment: .center) {
            if prevQueueSong != nil {
                artworkPageSlot(
                    image: neighborArtworkImage,
                    maxHeight: cardHeight,
                    horizontalPadding: horizontalPadding,
                    pageWidth: pageWidth
                )
                .offset(x: -pageWidth)
            }

            artworkPageSlot(
                image: displayedCurrentArtwork,
                maxHeight: cardHeight,
                horizontalPadding: horizontalPadding,
                pageWidth: pageWidth,
                includesCanvas: true
            )

            if nextQueueSong != nil {
                artworkPageSlot(
                    image: neighborArtworkImage,
                    maxHeight: cardHeight,
                    horizontalPadding: horizontalPadding,
                    pageWidth: pageWidth
                )
                .offset(x: pageWidth)
            }
        }
        .frame(width: pageWidth, height: cardHeight + 36, alignment: .center)
        .offset(x: artworkDragOffset)
        .frame(width: pageWidth, height: cardHeight + 36, alignment: .center)
        .clipped()
        .contentShape(Rectangle())
        .highPriorityGesture(artworkSwipeGesture(pageWidth: pageWidth))
        .onTapGesture {
            guard np.hasVideo else { return }
            showQueue = true
            player.setVideoMode()
        }
    }

    private func artworkPageSlot(
        image: UIImage?,
        maxHeight: CGFloat,
        horizontalPadding: CGFloat,
        pageWidth: CGFloat,
        includesCanvas: Bool = false
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

        return ZStack {
            artworkImage(image)
            if includesCanvas {
                CanvasVideoView(
                    videoId: np.videoId,
                    title: np.title,
                    artist: np.displayArtist.isEmpty ? np.artist : np.displayArtist,
                    album: np.albumTitle.isEmpty ? nil : np.albumTitle,
                    isPlaying: np.isPlaying,
                    enabled: settings.canvasEnabled,
                    onDominantColorsChange: { canvasDominantColors = $0 }
                )
            }
        }
        .aspectRatio(artworkAspectRatio, contentMode: .fit)
        .frame(maxHeight: maxHeight)
        .clipShape(shape)
        .shadow(
            color: Color.black.opacity(activeColorScheme == .light ? 0.14 : 0.34),
            radius: 26,
            x: 0,
            y: 10
        )
        .scaleEffect(np.isPlaying ? 1.0 : 0.78)
        .animation(.easeInOut(duration: 0.14), value: np.isPlaying)
        .padding(.horizontal, horizontalPadding)
        .frame(width: pageWidth, height: maxHeight + 36, alignment: .center)
    }

    private func artworkImage(_ uiImage: UIImage?) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

        return Group {
            if let uiImage {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFit()
            } else {
                Rectangle()
                    .fill(primaryForeground.opacity(0.1))
                    .overlay {
                        Image(systemName: "music.note")
                            .font(.system(size: 56))
                            .foregroundStyle(secondaryForeground)
                    }
            }
        }
        .clipShape(shape)
    }

    private func progressSlider(horizontalPadding: CGFloat) -> some View {
        VStack(spacing: 6) {
            ProgressBar(
                progress: Binding(
                    get: { isEditingSlider ? editingProgress : np.progress },
                    set: { editingProgress = $0 }
                ),
                accentColor: primaryForeground,
                isPlaying: np.isPlaying,
                onEditingChanged: { editing in
                    if editing {
                        editingProgress = np.progress
                    } else {
                        let target = TimeInterval(editingProgress) * np.duration
                        player.seek(to: target)
                        np.currentTime = target
                        player.updateNowPlayingProgress()
                    }
                    isEditingSlider = editing
                }
            )
            .foregroundStyle(primaryForeground)
            .tint(primaryForeground)
            .environment(\.colorScheme, activeColorScheme)

            HStack(spacing: 8) {
                Text(DurationFormat.playbackTime(isEditingSlider
                    ? TimeInterval(editingProgress) * np.duration
                    : np.currentTime))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(secondaryForeground)

                Spacer(minLength: 4)

                if let statusText = seekbarStatusText {
                    Text(statusText)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(mutedGreyText)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Text(DurationFormat.playbackTime(np.duration))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(secondaryForeground)
            }
        }
        .padding(.horizontal, horizontalPadding)
    }
}

private extension Color {
    func blended(over base: Color) -> Color {
        let top = UIColor(self)
        let bottom = UIColor(base)

        var tr: CGFloat = 0
        var tg: CGFloat = 0
        var tb: CGFloat = 0
        var ta: CGFloat = 0
        var br: CGFloat = 0
        var bg: CGFloat = 0
        var bb: CGFloat = 0
        var ba: CGFloat = 0

        guard top.getRed(&tr, green: &tg, blue: &tb, alpha: &ta),
              bottom.getRed(&br, green: &bg, blue: &bb, alpha: &ba) else {
            return base
        }

        let alpha = min(max(ta, 0), 1)
        let r = tr * alpha + br * (1 - alpha)
        let g = tg * alpha + bg * (1 - alpha)
        let b = tb * alpha + bb * (1 - alpha)
        return Color(red: Double(r), green: Double(g), blue: Double(b))
    }
}
