//
//  PlayerHeaderViews.swift
//  Nugget
//
//  Created on 2/07/2026.
//

import SwiftUI

/// Title + artist marquee block shared by the FullPlayer, Queue and Lyrics
/// header rows with optional inline or right-aligned audio quality badge support.
struct PlayerTitleBlock: View {
    var title: String
    var artist: String
    var spacing: CGFloat = 2
    var titleFont: Font = .body.weight(.semibold)
    var titleHeight: CGFloat = 24
    var titleColor: Color = .white
    var artistColor: Color? = nil
    var badge: String? = nil
    var is256AAC: Bool = false
    var isDownloaded: Bool = false
    var showsBadge: Bool = true
    var placesBadgeOnTrailingEdge: Bool = false
    var resetKey: String = ""
    var onTitleTap: (() -> Void)? = nil

    private var effectiveBadgeText: String? {
        if let badge, !badge.isEmpty {
            return badge
        }
        return isDownloaded ? "DL" : nil
    }

    private var shouldRenderBadge: Bool {
        guard effectiveBadgeText != nil else { return false }
        return isDownloaded || showsBadge
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: spacing) {
                HStack(alignment: .center, spacing: 6) {
                    Group {
                        if let onTitleTap {
                            Button(action: onTitleTap) {
                                MarqueeText(
                                    text: title,
                                    font: titleFont,
                                    frameHeight: titleHeight,
                                    textColor: titleColor
                                )
                                .id("\(resetKey)|\(title)")
                            }
                            .buttonStyle(.plain)
                        } else {
                            MarqueeText(
                                text: title,
                                font: titleFont,
                                frameHeight: titleHeight,
                                textColor: titleColor
                            )
                            .id("\(resetKey)|\(title)")
                        }
                    }

                    if !placesBadgeOnTrailingEdge, shouldRenderBadge, let text = effectiveBadgeText {
                        AudioQualityBadge(
                            badge: text,
                            is256AAC: is256AAC,
                            isPlayerSurface: true,
                            isDownloaded: isDownloaded
                        )
                    }
                }

                if !artist.isEmpty {
                    Text(artist)
                        .font(.subheadline)
                        .foregroundStyle(artistColor ?? titleColor.opacity(0.7))
                        .lineLimit(1)
                }
            }

            if placesBadgeOnTrailingEdge, shouldRenderBadge, let text = effectiveBadgeText {
                AudioQualityBadge(
                    badge: text,
                    is256AAC: is256AAC,
                    isPlayerSurface: true,
                    isDownloaded: isDownloaded
                )
            }
        }
    }
}

/// Like toggle for player surfaces (FullPlayer, Queue, Lyrics).
/// When Spotify integration is enabled:
/// - Both YT Music & Spotify liked -> full heart in `activeColor` (.red)
/// - YT Music only -> left half filled in `inactiveColor` (white/black per theme), right outline
/// - Spotify only -> right half filled in `inactiveColor` (white/black per theme), left outline
/// - Neither liked -> outline heart in `inactiveColor`
struct PlayerLikeButton: View {
    var isYouTubeLiked: Bool
    var isSpotifyLiked: Bool = false
    var isSpotifyEnabled: Bool = false
    var activeColor: Color = .red
    var inactiveColor: Color = .white
    var fontSize: CGFloat = 17
    let onToggle: () -> Void

    private enum HalfSide {
        case left
        case right
    }

    var body: some View {
        Button(action: onToggle) {
            heartIcon
                .frame(width: 36, height: 36)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityText)
    }

    @ViewBuilder
    private var heartIcon: some View {
        if !isSpotifyEnabled {
            Image(systemName: isYouTubeLiked ? "heart.fill" : "heart")
                .font(.system(size: fontSize, weight: .regular))
                .foregroundStyle(isYouTubeLiked ? activeColor : inactiveColor)
        } else if isYouTubeLiked && isSpotifyLiked {
            Image(systemName: "heart.fill")
                .font(.system(size: fontSize, weight: .regular))
                .foregroundStyle(activeColor)
        } else if isYouTubeLiked {
            halfFilledHeart(side: .left)
        } else if isSpotifyLiked {
            halfFilledHeart(side: .right)
        } else {
            Image(systemName: "heart")
                .font(.system(size: fontSize, weight: .regular))
                .foregroundStyle(inactiveColor)
        }
    }

    private func halfFilledHeart(side: HalfSide) -> some View {
        ZStack {
            Image(systemName: "heart")
                .font(.system(size: fontSize, weight: .regular))
                .foregroundStyle(inactiveColor)

            Image(systemName: "heart.fill")
                .font(.system(size: fontSize, weight: .regular))
                .foregroundStyle(inactiveColor)
                .mask {
                    GeometryReader { proxy in
                        let halfWidth = proxy.size.width * 0.5
                        HStack(spacing: 0) {
                            if side == .right {
                                Spacer(minLength: 0)
                            }
                            Rectangle()
                                .frame(width: halfWidth, height: proxy.size.height)
                            if side == .left {
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }
        }
    }

    private var accessibilityText: String {
        if !isSpotifyEnabled {
            return isYouTubeLiked ? "Unlike" : "Like"
        }
        switch (isYouTubeLiked, isSpotifyLiked) {
        case (true, true):
            return "Unlike from YouTube Music and Spotify"
        case (true, false):
            return "Liked on YouTube Music; tap to also like on Spotify"
        case (false, true):
            return "Liked on Spotify; tap to also like on YouTube Music"
        case (false, false):
            return "Like on YouTube Music and Spotify"
        }
    }
}

/// Options button for player surfaces. The options sheet stays owned by the caller.
struct PlayerOptionsButton: View {
    var color: Color = .white
    var systemImage: String = "ellipsis"
    var fontSize: CGFloat = 18
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: fontSize, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 36, height: 36)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Song options")
    }
}
