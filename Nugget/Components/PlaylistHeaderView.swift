//
//  PlaylistHeaderView.swift
//  Nugget
//
//  
//

import SwiftUI

enum PlaylistBannerMetrics {
    static let height: CGFloat = 330
}

struct PlaylistHeaderToolbarBackground: ViewModifier {
    let isTranslucent: Bool
    let accentColor: Color
    let isVisible: Bool

    func body(content: Content) -> some View {
        let backgroundStyle = isTranslucent
            ? AnyShapeStyle(.ultraThinMaterial)
            : AnyShapeStyle(
                LinearGradient(
                    stops: [
                        .init(color: accentColor.opacity(0.5), location: 0),
                        .init(color: accentColor.opacity(0), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )

        Group {
            if isVisible {
                content
                    .toolbarBackground(backgroundStyle, for: .navigationBar)
                    .toolbarBackground(.visible, for: .navigationBar)
            } else {
                content.toolbarBackground(.hidden, for: .navigationBar)
            }
        }
    }
}

extension View {
    func playlistHeaderToolbarBackground(
        isTranslucent: Bool,
        accentColor: Color,
        isVisible: Bool
    ) -> some View {
        modifier(PlaylistHeaderToolbarBackground(
            isTranslucent: isTranslucent,
            accentColor: accentColor,
            isVisible: isVisible
        ))
    }
}

struct PlaylistHeaderBackdrop: View {
    let imageURL: String?
    let accentColor: Color
    var icon: String = "music.note.list"
    var height: CGFloat = PlaylistBannerMetrics.height

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                if let imageURL {
                    AsyncImageView(url: imageURL)
                        .frame(width: geometry.size.width, height: height)
                        .blur(radius: 16)
                        .scaleEffect(1.08)
                        .overlay(Color.black.opacity(0.3))
                } else {
                    LinearGradient(
                        colors: [accentColor.opacity(0.5), accentColor.opacity(0.18), Color(.systemBackground)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: icon)
                        .font(.system(size: 220, weight: .regular))
                        .foregroundStyle(.white.opacity(0.18))
                        .blur(radius: 16)
                        .offset(y: -24)
                }

                LinearGradient(
                    stops: [
                        .init(color: Color(.systemBackground).opacity(0.12), location: 0),
                        .init(color: Color(.systemBackground).opacity(0.12), location: 0.48),
                        .init(color: Color(.systemBackground).opacity(0.12), location: 0.72),
                        .init(color: Color(.systemBackground), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .frame(width: geometry.size.width, height: height)
            .clipped()
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

struct PlaylistBannerContent<Artwork: View, Details: View>: View {
    let title: String
    let metadata: String?
    let subtitle: String?
    let accentColor: Color
    let onDownload: (() -> Void)?
    let controlsEnabled: Bool
    let onPlay: () -> Void
    let onShuffle: () -> Void
    let artwork: Artwork
    let details: Details

    init(
        title: String,
        metadata: String?,
        subtitle: String?,
        accentColor: Color,
        onDownload: (() -> Void)?,
        controlsEnabled: Bool = true,
        onPlay: @escaping () -> Void,
        onShuffle: @escaping () -> Void,
        @ViewBuilder artwork: () -> Artwork,
        @ViewBuilder details: () -> Details
    ) {
        self.title = title
        self.metadata = metadata
        self.subtitle = subtitle
        self.accentColor = accentColor
        self.onDownload = onDownload
        self.controlsEnabled = controlsEnabled
        self.onPlay = onPlay
        self.onShuffle = onShuffle
        self.artwork = artwork()
        self.details = details()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 97)

            HStack(spacing: 16) {
                artwork

                VStack(alignment: .leading, spacing: 8) {
                    Text(title)
                        .font(.title2.weight(.bold))
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)

                    if let metadata, !metadata.isEmpty {
                        Text(metadata)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            details
                .padding(.top, subtitle == nil ? 0 : 12)

            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .padding(.top, 12)
            }

            Spacer(minLength: 16)

            HStack {
                if let onDownload {
                    Button(action: onDownload) {
                        Image(systemName: "arrow.down")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 52, height: 52)
                            .background(Circle().fill(.black.opacity(0.34)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Download all")
                    .disabled(!controlsEnabled)
                }

                Spacer()

                HStack(spacing: 24) {
                    Button(action: onShuffle) {
                        Image(systemName: "shuffle")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 48, height: 52)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Shuffle")
                    .disabled(!controlsEnabled)

                    Button(action: onPlay) {
                        Image(systemName: "play.fill")
                            .font(.title2)
                            .foregroundStyle(.white)
                            .frame(width: 64, height: 64)
                            .background(Circle().fill(accentColor))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Play all")
                    .disabled(!controlsEnabled)
                }
            }
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
        .frame(height: PlaylistBannerMetrics.height)
    }
}

struct PlaylistArtworkTile: View {
    let imageURL: String?
    var icon: String = "music.note.list"
    var accentColor: Color = .accentColor
    var usesAccentBackground = true
    var usesSharedHeartBadge = false
    var isYouTubeLiked = false
    var isSpotifyLiked = false
    var isSpotifyEnabled = false
    var size: CGFloat = 56

    private var cornerRadius: CGFloat {
        size * 0.18
    }

    var body: some View {
        ZStack {
            if let imageURL {
                AsyncImageView(url: imageURL)
            } else if usesAccentBackground {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [accentColor.opacity(0.55), accentColor],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                if usesSharedHeartBadge {
                    PlatformHeartIcon(
                        isYouTubeLiked: isYouTubeLiked,
                        isSpotifyLiked: isSpotifyLiked,
                        isSpotifyEnabled: isSpotifyEnabled,
                        outlineColor: .white,
                        fillColor: .white,
                        size: size * 0.47
                    )
                    .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: size * 0.42, weight: .medium))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                }
            } else {
                AsyncImageView(url: nil)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .shadow(color: .black.opacity(0.15), radius: size > 70 ? 12 : 3, y: 1)
    }
}

struct PlaylistHeaderView: View {
    let title: String
    let subtitle: String?
    let icon: String
    let songCount: Int
    let duration: Int
    let accentColor: Color
    let onDownload: (() -> Void)?
    let onPlay: () -> Void
    let onShuffle: () -> Void

    init(
        title: String,
        subtitle: String? = nil,
        icon: String = "folder.fill",
        songCount: Int,
        duration: Int,
        accentColor: Color = .accentColor,
        onDownload: (() -> Void)? = nil,
        onPlay: @escaping () -> Void,
        onShuffle: @escaping () -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.songCount = songCount
        self.duration = duration
        self.accentColor = accentColor
        self.onDownload = onDownload
        self.onPlay = onPlay
        self.onShuffle = onShuffle
    }

    var body: some View {
        ZStack(alignment: .top) {
            PlaylistHeaderBackdrop(
                imageURL: nil,
                accentColor: accentColor,
                icon: icon
            )

            PlaylistBannerContent(
                title: title,
                metadata: songCount > 0 ? metadataLine : nil,
                subtitle: subtitle,
                accentColor: accentColor,
                onDownload: onDownload,
                controlsEnabled: songCount > 0,
                onPlay: onPlay,
                onShuffle: onShuffle
            ) {
                PlaylistArtworkTile(
                    imageURL: nil,
                    icon: icon,
                    accentColor: accentColor,
                    size: 88
                )
            } details: {
                EmptyView()
            }
        }
    }

    private var metadataLine: String {
        var parts: [String] = []
        parts.append("\(songCount) \(songCount == 1 ? "song" : "songs")")
        if duration > 0 {
            parts.append(duration.formattedDuration)
        }
        return parts.joined(separator: " · ")
    }
}
