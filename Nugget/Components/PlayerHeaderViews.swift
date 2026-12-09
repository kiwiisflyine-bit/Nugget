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

/// Dislike action button for player surfaces using a cross (`xmark`) icon
/// sized to match `PlayerLikeButton`.
struct PlayerDislikeButton: View {
    var isDisliked: Bool = false
    var activeColor: Color = .white
    var inactiveColor: Color = .white
    var fontSize: CGFloat = 24
    let onDislike: () -> Void

    private var iconScale: CGFloat {
        fontSize / 24.0
    }

    var body: some View {
        Button(action: onDislike) {
            Image(systemName: "xmark")
                .font(.system(
                    size: max(14, fontSize * 0.62),
                    weight: isDisliked ? .heavy : .semibold
                ))
                .foregroundStyle(isDisliked ? activeColor : inactiveColor.opacity(0.85))
                .frame(width: 36 * iconScale, height: 36 * iconScale)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Dislike song")
    }
}

/// Shared heart icon with cutout "Y" (YouTube) or "S" (Spotify) when liked
/// on a single platform, and a solid heart when liked on both or when
/// Spotify integration is off.
struct PlatformHeartIcon: View {
    let isYouTubeLiked: Bool
    let isSpotifyLiked: Bool
    var isSpotifyEnabled: Bool = false
    var outlineColor: Color = .white.opacity(0.85)
    var fillColor: Color = .white
    var size: CGFloat = 26

    private var effectiveYouTubeLiked: Bool {
        isYouTubeLiked
    }

    private var effectiveSpotifyLiked: Bool {
        isSpotifyEnabled && isSpotifyLiked
    }

    private var isAnyLiked: Bool {
        effectiveYouTubeLiked || effectiveSpotifyLiked
    }

    private var badgeLetter: String? {
        guard isSpotifyEnabled else { return nil }
        if effectiveYouTubeLiked && effectiveSpotifyLiked {
            return nil
        } else if effectiveYouTubeLiked {
            return "Y"
        } else if effectiveSpotifyLiked {
            return "S"
        } else {
            return nil
        }
    }

    var body: some View {
        ZStack {
            if isAnyLiked {
                ZStack {
                    PlayerHeartShape()
                        .fill(fillColor)

                    if let letter = badgeLetter {
                        Text(letter)
                            .font(.system(size: max(8, size * 0.38), weight: .heavy, design: .rounded))
                            .foregroundStyle(.black)
                            .offset(y: 0.5)
                            .blendMode(.destinationOut)
                    }
                }
                .compositingGroup()
            }

            PlayerHeartShape()
                .stroke(
                    isAnyLiked ? fillColor : outlineColor,
                    style: StrokeStyle(lineWidth: max(1.6, size * 0.077), lineCap: .round, lineJoin: .round)
                )
        }
        .frame(width: size, height: size)
    }
}

/// Like toggle for player and library surfaces using the shared Y/S heart.
struct PlayerLikeButton: View {
    var isYouTubeLiked: Bool
    var isSpotifyLiked: Bool = false
    var isSpotifyEnabled: Bool = false
    var activeColor: Color = .white
    var inactiveColor: Color = .white
    var fontSize: CGFloat = 24
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            PlatformHeartIcon(
                isYouTubeLiked: isYouTubeLiked,
                isSpotifyLiked: isSpotifyLiked,
                isSpotifyEnabled: isSpotifyEnabled,
                outlineColor: inactiveColor.opacity(0.85),
                fillColor: activeColor,
                size: fontSize
            )
            .frame(width: 36, height: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityText)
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

private struct PlayerHeartShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 24.0
        let sy = rect.height / 24.0

        var path = Path()
        path.move(to: CGPoint(x: 12.0 * sx, y: 21.0 * sy))
        path.addSVGcircularArc(
            from: CGPoint(x: 12.0, y: 21.0),
            to: CGPoint(x: 11.29, y: 20.71),
            radius: 1.0,
            largeArc: false,
            sweep: true,
            sx: sx,
            sy: sy
        )
        path.addLine(to: CGPoint(x: 3.52 * sx, y: 12.93 * sy))
        path.addSVGcircularArc(
            from: CGPoint(x: 3.52, y: 12.93),
            to: CGPoint(x: 3.52, y: 5.53),
            radius: 5.26,
            largeArc: false,
            sweep: true,
            sx: sx,
            sy: sy
        )
        path.addSVGcircularArc(
            from: CGPoint(x: 3.52, y: 5.53),
            to: CGPoint(x: 10.92, y: 5.53),
            radius: 5.24,
            largeArc: false,
            sweep: true,
            sx: sx,
            sy: sy
        )
        path.addLine(to: CGPoint(x: 12.0 * sx, y: 6.61 * sy))
        path.addLine(to: CGPoint(x: 13.08 * sx, y: 5.53 * sy))
        path.addSVGcircularArc(
            from: CGPoint(x: 13.08, y: 5.53),
            to: CGPoint(x: 20.48, y: 5.53),
            radius: 5.24,
            largeArc: false,
            sweep: true,
            sx: sx,
            sy: sy
        )
        path.addSVGcircularArc(
            from: CGPoint(x: 20.48, y: 5.53),
            to: CGPoint(x: 20.48, y: 12.93),
            radius: 5.26,
            largeArc: false,
            sweep: true,
            sx: sx,
            sy: sy
        )
        path.addLine(to: CGPoint(x: 12.71 * sx, y: 20.71 * sy))
        path.addSVGcircularArc(
            from: CGPoint(x: 12.71, y: 20.71),
            to: CGPoint(x: 12.0, y: 21.0),
            radius: 1.0,
            largeArc: false,
            sweep: true,
            sx: sx,
            sy: sy
        )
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

        let nx = -dy / chordLength
        let ny = dx / chordLength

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
