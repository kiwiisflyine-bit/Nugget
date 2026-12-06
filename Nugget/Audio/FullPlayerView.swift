//
//  FullPlayerView.swift
//  Nugget
//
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
    @State private var artworkEntryOffset: CGFloat = 0
    @State private var canvasDominantColors: [Color]?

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

    private var artworkAspectRatio: CGFloat {
        guard let uiImage = np.thumbnailUIImage, uiImage.size.height > 0 else {
            return 1
        }
        let ratio = uiImage.size.width / uiImage.size.height
        return max(0.75, min(1.78, ratio))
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
                                pendingRoute: $pendingRoute,
                                progressSlider: { progressSlider(horizontalPadding: horizontalPadding) }
                            )
                        } else if np.isVideoMode && np.hasVideo {
                            musicVideoContent
                        } else if showQueue {
                            QueueView(
                                showQueue: $showQueue,
                                isShuffleOn: $np.isShuffleOn,
                                isRepeatOn: $np.isRepeatOn,
                                editingProgress: $editingProgress,
                                isEditingSlider: $isEditingSlider,
                                pendingRoute: $pendingRoute,
                                progressSlider: { progressSlider(horizontalPadding: horizontalPadding) }
                            )
                        } else {
                            Spacer(minLength: isCompact ? 1 : 4)

                            artworkCard(maxHeight: maxCardHeight, horizontalPadding: horizontalPadding)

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
                                showQueue: $showQueue,
                                isRepeatOn: $np.isRepeatOn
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
        .animation(.easeInOut(duration: 0.24), value: collapseOffset)
        .animation(.easeInOut(duration: 0.24), value: showQueue)
        .simultaneousGesture(collapseDrag)
        .onChange(of: np.videoId) { _, _ in
            np.isVideoMode = false
            showLyrics = false
            showQueue = false
            preloadLyrics()
        }
        .onChange(of: np.queueSongs.count) { _, _ in
            np.preloadNeighborArtwork()
            preloadLyrics()
        }
        .onChange(of: np.queueIndex) { _, _ in
            np.preloadNeighborArtwork()
        }
        .onChange(of: showQueue) { _, newValue in
            if newValue { np.preloadNeighborArtwork() }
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

    private func topBar(horizontalPadding: CGFloat) -> some View {
        HStack(spacing: 12) {
            Button {
                if showLyrics {
                    withAnimation(.easeInOut(duration: 0.24)) {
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

    private var artworkSwipe: some Gesture {
        DragGesture(minimumDistance: 20)
            .onEnded { value in
                guard settings.artworkSwipeNavigation else { return }
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                if value.translation.width < -60, np.hasNext {
                    np.playNext()
                    slideInArtwork(fromLeft: false)
                } else if value.translation.width > 60, np.hasPrevious {
                    np.playPrevious()
                    slideInArtwork(fromLeft: true)
                }
            }
    }

    private func slideInArtwork(fromLeft: Bool) {
        artworkEntryOffset = fromLeft ? -600 : 600
        withAnimation(.easeInOut(duration: 0.24)) {
            artworkEntryOffset = 0
        }
    }

    private var collapseDrag: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                guard value.translation.height > 0,
                      value.translation.height > abs(value.translation.width) else { return }
                collapseOffset = value.translation.height
            }
            .onEnded { value in
                defer { collapseOffset = 0 }
                let isVertical = value.translation.height > abs(value.translation.width)
                if isVertical, value.translation.height > 140 {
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

            Button {
                guard let song = np.currentSong else { return }
                Task { await likeStore.toggle(song: song) }
            } label: {
                FullPlayerPlatformHeartIcon(
                    isYouTubeLiked: isYouTubeLiked,
                    isSpotifyLiked: isSpotifyLiked,
                    outlineColor: primaryForeground.opacity(0.85),
                    fillColor: primaryForeground
                )
                .frame(width: 48, height: 48)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Like")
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
                artworkImage
                    .transition(.opacity)
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .animation(.easeOut(duration: 0.18), value: np.isVideoReady)
    }

    private func artworkCard(maxHeight: CGFloat, horizontalPadding: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return ZStack {
            artworkImage
            CanvasVideoView(
                videoId: np.videoId,
                title: np.title,
                artist: np.artist,
                album: np.albumTitle.isEmpty ? nil : np.albumTitle,
                isPlaying: np.isPlaying,
                enabled: settings.canvasEnabled,
                onDominantColorsChange: { canvasDominantColors = $0 }
            )
        }
        .aspectRatio(artworkAspectRatio, contentMode: .fit)
        .frame(maxHeight: maxHeight)
        .clipShape(shape)
        .shadow(
            color: Color.black.opacity(activeColorScheme == .light ? 0.18 : 0.42),
            radius: 22,
            x: 0,
            y: 12
        )
        .scaleEffect(np.isPlaying ? 1.0 : 0.78)
        .animation(.easeInOut(duration: 0.14), value: np.isPlaying)
        .offset(x: artworkEntryOffset)
        .gesture(artworkSwipe)
        .onTapGesture {
            guard np.hasVideo else { return }
            showQueue = true
            player.setVideoMode()
        }
        .padding(.horizontal, horizontalPadding)
    }

    private var artworkImage: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Group {
            if let uiImage = np.thumbnailUIImage {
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

private struct FullPlayerPlatformHeartIcon: View {
    let isYouTubeLiked: Bool
    let isSpotifyLiked: Bool
    let outlineColor: Color
    let fillColor: Color

    private var isAnyLiked: Bool {
        isYouTubeLiked || isSpotifyLiked
    }

    private var badgeLetter: String? {
        if isYouTubeLiked && isSpotifyLiked {
            return nil
        } else if isYouTubeLiked {
            return "Y"
        } else if isSpotifyLiked {
            return "S"
        } else {
            return nil
        }
    }

    var body: some View {
        ZStack {
            if isAnyLiked {
                ZStack {
                    FullPlayerHeartShape()
                        .fill(fillColor)

                    if let letter = badgeLetter {
                        Text(letter)
                            .font(.system(size: 10, weight: .heavy, design: .rounded))
                            .foregroundStyle(.black)
                            .offset(y: 0.5)
                            .blendMode(.destinationOut)
                    }
                }
                .compositingGroup()
            }

            FullPlayerHeartShape()
                .stroke(
                    isAnyLiked ? fillColor : outlineColor,
                    style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round)
                )
        }
        .frame(width: 26, height: 26)
    }
}

private struct FullPlayerHeartShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 24.0
        let sy = rect.height / 24.0

        var path = Path()

        // M12 21
        path.move(to: CGPoint(x: 12.0 * sx, y: 21.0 * sy))

        // a1 1 0 0 1-.71-.29
        path.addSVGcircularArc(
            from: CGPoint(x: 12.0, y: 21.0),
            to: CGPoint(x: 11.29, y: 20.71),
            radius: 1.0,
            largeArc: false,
            sweep: true,
            sx: sx,
            sy: sy
        )

        // l-7.77-7.78 -> (3.52, 12.93)
        path.addLine(to: CGPoint(x: 3.52 * sx, y: 12.93 * sy))

        // a5.26 5.26 0 0 1 0-7.4 -> (3.52, 5.53)
        path.addSVGcircularArc(
            from: CGPoint(x: 3.52, y: 12.93),
            to: CGPoint(x: 3.52, y: 5.53),
            radius: 5.26,
            largeArc: false,
            sweep: true,
            sx: sx,
            sy: sy
        )

        // a5.24 5.24 0 0 1 7.4 0 -> (10.92, 5.53)
        path.addSVGcircularArc(
            from: CGPoint(x: 3.52, y: 5.53),
            to: CGPoint(x: 10.92, y: 5.53),
            radius: 5.24,
            largeArc: false,
            sweep: true,
            sx: sx,
            sy: sy
        )

        // l1.08 1.08 -> (12.0, 6.61)
        path.addLine(to: CGPoint(x: 12.0 * sx, y: 6.61 * sy))

        // l1.08-1.08 -> (13.08, 5.53)
        path.addLine(to: CGPoint(x: 13.08 * sx, y: 5.53 * sy))

        // a5.24 5.24 0 0 1 7.4 0 -> (20.48, 5.53)
        path.addSVGcircularArc(
            from: CGPoint(x: 13.08, y: 5.53),
            to: CGPoint(x: 20.48, y: 5.53),
            radius: 5.24,
            largeArc: false,
            sweep: true,
            sx: sx,
            sy: sy
        )

        // a5.26 5.26 0 0 1 0 7.4 -> (20.48, 12.93)
        path.addSVGcircularArc(
            from: CGPoint(x: 20.48, y: 5.53),
            to: CGPoint(x: 20.48, y: 12.93),
            radius: 5.26,
            largeArc: false,
            sweep: true,
            sx: sx,
            sy: sy
        )

        // l-7.77 7.78 -> (12.71, 20.71)
        path.addLine(to: CGPoint(x: 12.71 * sx, y: 20.71 * sy))

        // a1 1 0 0 1-.71.29 -> (12.0, 21.0)
        path.addSVGcircularArc(
            from: CGPoint(x: 12.71, y: 20.71),
            to: CGPoint(x: 12.0, y: 21.0),
            radius: 1.0,
            largeArc: false,
            sweep: true,
            sx: sx,
            sy: sy
        )

        // z
        path.closeSubpath()
        return path
    }
}

private extension Path {
    mutating func addSVGcircularArc(
        from p1: CGPoint,
        to p2: CGPoint,
        radius r: CGFloat,
        largeArc: Bool,
        sweep: Bool,
        sx: CGFloat,
        sy: CGFloat
    ) {
        let dx = p2.x - p1.x
        let dy = p2.y - p1.y
        let chordLength = hypot(dx, dy)
        guard chordLength > .ulpOfOne else { return }

        let clampedRadius = max(r, chordLength / 2.0)
        let halfChord = chordLength / 2.0
        let centerOffset = sqrt(max(0.0, clampedRadius * clampedRadius - halfChord * halfChord))

        let midX = (p1.x + p2.x) / 2.0
        let midY = (p1.y + p2.y) / 2.0

        // Perpendicular unit vector
        let nx = -dy / chordLength
        let ny = dx / chordLength

        // Choose center matching largeArc and sweep flags in SVG coordinates
        let sign: CGFloat = (largeArc == sweep) ? -1.0 : 1.0
        let cx = midX + sign * centerOffset * nx
        let cy = midY + sign * centerOffset * ny

        let startAngle = atan2(p1.y - cy, p1.x - cx)
        var deltaAngle = atan2(p2.y - cy, p2.x - cx) - startAngle

        if sweep {
            if deltaAngle < 0 { deltaAngle += 2.0 * .pi }
        } else {
            if deltaAngle > 0 { deltaAngle -= 2.0 * .pi }
        }

        // Split into segments <= 90 degrees for accurate cubic Bezier approximation
        let segments = max(1, Int(ceil(abs(deltaAngle) / (.pi / 2.0))))
        let stepAngle = deltaAngle / CGFloat(segments)

        var currentAngle = startAngle
        for _ in 0..<segments {
            let nextAngle = currentAngle + stepAngle
            let t = tan(stepAngle / 4.0)
            let alpha = (4.0 / 3.0) * t

            let cos1 = cos(currentAngle)
            let sin1 = sin(currentAngle)
            let cos2 = cos(nextAngle)
            let sin2 = sin(nextAngle)

            let q1x = cx + clampedRadius * cos1
            let q1y = cy + clampedRadius * sin1
            let q2x = cx + clampedRadius * cos2
            let q2y = cy + clampedRadius * sin2

            let cp1x = q1x - alpha * clampedRadius * sin1
            let cp1y = q1y + alpha * clampedRadius * cos1
            let cp2x = q2x + alpha * clampedRadius * sin2
            let cp2y = q2y - alpha * clampedRadius * cos2

            addCurve(
                to: CGPoint(x: q2x * sx, y: q2y * sy),
                control1: CGPoint(x: cp1x * sx, y: cp1y * sy),
                control2: CGPoint(x: cp2x * sx, y: cp2y * sy)
            )

            currentAngle = nextAngle
        }
    }
}

private extension Color {
    func blended(over base: Color) -> Color {
        let top = UIColor(self)
        let bottom = UIColor(base)

        var tr: CGFloat = 0, tg: CGFloat = 0, tb: CGFloat = 0, ta: CGFloat = 0
        var br: CGFloat = 0, bg: CGFloat = 0, bb: CGFloat = 0, ba: CGFloat = 0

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
