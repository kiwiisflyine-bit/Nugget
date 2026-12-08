//
//  PlayerComponents.swift
//  Nugget
//
//
//

import SwiftUI
import AVKit

private func playerInkColor(for colorScheme: ColorScheme) -> Color {
    colorScheme == .light ? .black : .white
}

// MARK: - ProgressBar
struct ProgressBar: View {
    @Binding var progress: Float
    let accentColor: Color
    let isPlaying: Bool
    let onEditingChanged: (Bool) -> Void
    @Environment(\.colorScheme) private var colorScheme

    private var ink: Color { playerInkColor(for: colorScheme) }

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let elapsedWidth = max(0, min(width, width * CGFloat(progress)))

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(ink.opacity(0.16))
                    .frame(height: 6)

                Capsule()
                    .fill(ink.opacity(0.85))
                    .frame(width: elapsedWidth, height: 6)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        onEditingChanged(true)
                        let loc = value.location.x
                        let percent = max(0, min(1, loc / width))
                        progress = Float(percent)
                    }
                    .onEnded { value in
                        let loc = value.location.x
                        let percent = max(0, min(1, loc / width))
                        progress = Float(percent)
                        onEditingChanged(false)
                    }
            )
        }
        .frame(height: 24)
    }
}

// MARK: - PlaybackControlsRow
struct PlayerPlayPauseButton: View {
    let isPlaying: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    private static let transitionDuration: TimeInterval = 0.16

    private var circleFill: Color {
        colorScheme == .light ? .black : .white
    }

    private var glyphColor: Color {
        colorScheme == .light ? .white : .black
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(circleFill)
                    .frame(width: 66, height: 66)

                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .id(isPlaying)
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(glyphColor)
                    .offset(x: isPlaying ? 0 : 1.5)
                    .transition(
                        .asymmetric(
                            insertion: .scale(scale: 0.86).combined(with: .opacity),
                            removal: .scale(scale: 0.86).combined(with: .opacity)
                        )
                    )
            }
            .frame(width: 66, height: 66)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .frame(width: 84, height: 84)
        .animation(.easeInOut(duration: Self.transitionDuration), value: isPlaying)
        .accessibilityLabel(isPlaying ? "Pause" : "Play")
    }
}

struct PlaybackControlsRow: View {
    let isPlaying: Bool
    let hasPrevious: Bool
    let hasNext: Bool

    let onPrevious: () -> Void
    let onPlayPause: () -> Void
    let onNext: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    private var ink: Color { playerInkColor(for: colorScheme) }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onPrevious) {
                Image(systemName: "backward.fill")
                    .font(.title)
                    .foregroundStyle(ink)
                    .frame(width: 48, height: 48)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(!hasPrevious)
            .opacity(hasPrevious ? 1 : 0.3)
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Previous")

            PlayerPlayPauseButton(isPlaying: isPlaying, action: onPlayPause)
                .frame(maxWidth: .infinity)

            Button(action: onNext) {
                Image(systemName: "forward.fill")
                    .font(.title)
                    .foregroundStyle(ink)
                    .frame(width: 48, height: 48)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(!hasNext)
            .opacity(hasNext ? 1 : 0.3)
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Next")
        }
        .padding(.horizontal, 24)
    }
}

struct PlayerTransportAirPlayFooter: View {
    let isPlaying: Bool
    let hasPrevious: Bool
    let hasNext: Bool
    let onPrevious: () -> Void
    let onPlayPause: () -> Void
    let onNext: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            PlaybackControlsRow(
                isPlaying: isPlaying,
                hasPrevious: hasPrevious,
                hasNext: hasNext,
                onPrevious: onPrevious,
                onPlayPause: onPlayPause,
                onNext: onNext
            )
            .animation(.easeInOut(duration: 0.16), value: isPlaying)

            HStack {
                Spacer()
                PlayerAirPlayControl()
                Spacer()
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 16)
    }
}

// MARK: - SecondaryActionsRow (Lyrics left, AirPlay center, Shuffle right)
struct SecondaryActionsRow: View {
    @Binding var showLyrics: Bool
    @Binding var isShuffleOn: Bool
    var onSelectLyrics: (() -> Void)? = nil
    @Environment(\.colorScheme) private var colorScheme

    private var ink: Color { playerInkColor(for: colorScheme) }

    init(
        showLyrics: Binding<Bool> = .constant(false),
        isShuffleOn: Binding<Bool>,
        onSelectLyrics: (() -> Void)? = nil
    ) {
        self._showLyrics = showLyrics
        self._isShuffleOn = isShuffleOn
        self.onSelectLyrics = onSelectLyrics
    }

    var body: some View {
        HStack(spacing: 0) {
            Button {
                if let onSelectLyrics {
                    onSelectLyrics()
                } else {
                    withAnimation(.easeInOut(duration: 0.24)) {
                        showLyrics.toggle()
                    }
                }
            } label: {
                ZStack {
                    if showLyrics {
                        Circle()
                            .fill(ink.opacity(0.15))
                            .frame(width: 40, height: 40)
                    }
                    Image(systemName: showLyrics ? "quote.bubble.fill" : "quote.bubble")
                        .font(.title3)
                        .foregroundStyle(showLyrics ? ink : ink.opacity(0.7))
                }
                .frame(width: 52, height: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Lyrics")

            PlayerAirPlayControl()
                .frame(maxWidth: .infinity)

            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    isShuffleOn.toggle()
                    if isShuffleOn {
                        NowPlaying.shared.shuffleQueue()
                    } else {
                        NowPlaying.shared.disableShuffle()
                    }
                }
            } label: {
                ZStack {
                    if isShuffleOn {
                        Circle()
                            .fill(ink.opacity(0.15))
                            .frame(width: 40, height: 40)
                    }
                    Image(systemName: "shuffle")
                        .font(.title3)
                        .foregroundStyle(isShuffleOn ? ink : ink.opacity(0.7))
                }
                .frame(width: 52, height: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            .accessibilityLabel(isShuffleOn ? "Disable shuffle" : "Enable shuffle")
        }
        .padding(.vertical, 16)
    }
}

struct PlayerAirPlayControl: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Image(systemName: "airplayaudio")
                .font(.title3)
                .foregroundStyle(playerInkColor(for: colorScheme).opacity(0.7))

            AirPlayButton()
                .frame(width: 52, height: 48)
        }
        .frame(width: 52, height: 48)
        .contentShape(Rectangle())
        .accessibilityLabel("AirPlay")
    }
}

// MARK: - AirPlayButton
struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: UIViewRepresentableContext<Self>) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = UIColor.clear
        picker.activeTintColor = UIColor.clear
        picker.prioritizesVideoDevices = false
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: UIViewRepresentableContext<Self>) {}
}

// MARK: - AirPlayRouteButton
struct AirPlayRouteButton: UIViewRepresentable {
    var activeTintColor: UIColor? = nil
    var tintColor: UIColor? = nil

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        if let tintColor {
            picker.tintColor = tintColor
        }
        if let activeTintColor {
            picker.activeTintColor = activeTintColor
        }
        picker.prioritizesVideoDevices = false
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        if let tintColor {
            uiView.tintColor = tintColor
        }
        if let activeTintColor {
            uiView.activeTintColor = activeTintColor
        }
    }
}
