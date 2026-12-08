//
//  CanvasVideoView.swift
//  Nugget
//

import AVFoundation
import SwiftUI
import UIKit

struct CanvasVideoView: View {
    let videoId: String?
    let title: String
    let artist: String
    let album: String?
    let isPlaying: Bool
    let enabled: Bool
    let onDominantColorsChange: ([Color]?) -> Void
    let onCanvasResolved: ((Bool) -> Void)?

    @State private var clipURL: URL?
    @State private var revealed = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.clear
                    .frame(width: geo.size.width, height: geo.size.height)
                    .task(id: "\(videoId ?? "")-\(enabled)") {
                        onDominantColorsChange(nil)
                        await resolve()
                    }

                if let activeURL = clipURL {
                    CanvasLooperView(
                        url: activeURL,
                        isPlaying: isPlaying,
                        onFirstFrame: {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                revealed = true
                            }
                        },
                        onPlaybackFailed: {
                            handlePlaybackFailed()
                        }
                    )
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    .opacity(revealed ? 1 : 0)
                    .task(id: activeURL) {
                        let colors = await dominantColors(from: activeURL)
                        guard !Task.isCancelled else { return }
                        onDominantColorsChange(colors)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
    }

    private func handlePlaybackFailed() {
        revealed = false
        clipURL = nil
        onCanvasResolved?(false)
    }

    private func resolve() async {
        revealed = false
        clipURL = nil
        onCanvasResolved?(false)

        guard enabled, let videoId else {
            return
        }

        if let cached = await CanvasRepository.shared.cachedClip(videoId: videoId) {
            guard !Task.isCancelled else { return }
            clipURL = cached.url
            onCanvasResolved?(true)
        }

        guard let clip = await CanvasRepository.shared.canvasFor(
            videoId: videoId,
            title: title,
            artist: artist,
            album: album
        ) else {
            guard !Task.isCancelled else { return }
            return
        }

        guard !Task.isCancelled else { return }
        if clipURL != clip.url {
            revealed = false
        }
        clipURL = clip.url
        onCanvasResolved?(true)
    }

    private func dominantColors(from url: URL) async -> [Color]? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true

        do {
            let (image, _) = try await generator.image(
                at: CMTime(seconds: 0.5, preferredTimescale: 600)
            )
            return UIImage(cgImage: image).extractDominantColors()
        } catch {
            return nil
        }
    }
}

@MainActor
final class CanvasPlayerPreloader {
    static let shared = CanvasPlayerPreloader()

    private var preparedURL: URL?
    private var preparedPlayer: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var prerollURL: URL?
    private var readinessObservation: NSKeyValueObservation?

    func preload(url: URL) {
        guard UIApplication.shared.applicationState == .active else { return }
        guard prerollURL != url else { return }

        let player = player(for: url)
        prerollURL = url

        readinessObservation = player.observe(
            \.status,
            options: [.initial, .new]
        ) { [weak self, weak player] _, _ in
            Task { @MainActor [weak self, weak player] in
                guard let self,
                      let player,
                      UIApplication.shared.applicationState == .active,
                      preparedURL == url,
                      preparedPlayer === player,
                      prerollURL == url,
                      player.status == .readyToPlay
                else { return }

                readinessObservation?.invalidate()
                readinessObservation = nil
                player.preroll(atRate: 1) { _ in }
            }
        }
    }

    func invalidate(url: URL) {
        if preparedURL == url {
            readinessObservation?.invalidate()
            readinessObservation = nil
            preparedPlayer?.pause()
            looper = nil
            preparedURL = nil
            preparedPlayer = nil
            prerollURL = nil
        }
    }

    func player(for url: URL) -> AVQueuePlayer {
        if preparedURL == url, let preparedPlayer {
            preparedPlayer.isMuted = true
            preparedPlayer.actionAtItemEnd = .advance
            return preparedPlayer
        }

        readinessObservation?.invalidate()
        readinessObservation = nil
        preparedPlayer?.pause()
        looper = nil

        let player = AVQueuePlayer()
        player.isMuted = true
        player.actionAtItemEnd = .advance
        player.allowsExternalPlayback = false
        player.audiovisualBackgroundPlaybackPolicy = .pauses
        player.preventsDisplaySleepDuringVideoPlayback = false

        let item = AVPlayerItem(url: url)
        looper = AVPlayerLooper(player: player, templateItem: item)

        preparedURL = url
        preparedPlayer = player
        prerollURL = nil
        return player
    }
}

private struct CanvasLooperView: UIViewRepresentable {
    let url: URL
    let isPlaying: Bool
    let onFirstFrame: () -> Void
    let onPlaybackFailed: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onFirstFrame: onFirstFrame,
            onPlaybackFailed: onPlaybackFailed
        )
    }

    func makeUIView(context: Context) -> CanvasPlayerUIView {
        let view = CanvasPlayerUIView()
        context.coordinator.attach(
            to: view,
            url: url,
            isPlaying: isPlaying
        )
        return view
    }

    func updateUIView(_ uiView: CanvasPlayerUIView, context: Context) {
        context.coordinator.update(
            url: url,
            isPlaying: isPlaying
        )
    }

    static func dismantleUIView(
        _ uiView: CanvasPlayerUIView,
        coordinator: Coordinator
    ) {
        coordinator.detach()
    }
}

private final class CanvasPlayerUIView: UIView {
    override static var layerClass: AnyClass {
        AVPlayerLayer.self
    }

    var playerLayer: AVPlayerLayer {
        // swiftlint:disable:next force_cast
        layer as! AVPlayerLayer
    }
}

/// Owns the queue player + looper for one clip URL.
@MainActor
private final class Coordinator {
    private weak var view: CanvasPlayerUIView?
    private var player: AVQueuePlayer?
    private var readyObservation: NSKeyValueObservation?
    private var itemStatusObservation: NSKeyValueObservation?
    private var currentURL: URL?
    private var isPlaying = false
    private var didReportFirstFrame = false
    private var didReportFailure = false
    private let onFirstFrame: () -> Void
    private let onPlaybackFailed: () -> Void
    private var backgroundObserver: NSObjectProtocol?
    private var foregroundObserver: NSObjectProtocol?
    private var failedObserver: NSObjectProtocol?

    init(
        onFirstFrame: @escaping () -> Void,
        onPlaybackFailed: @escaping () -> Void
    ) {
        self.onFirstFrame = onFirstFrame
        self.onPlaybackFailed = onPlaybackFailed

        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.player?.pause()
            }
        }

        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, isPlaying else { return }
                player?.play()
            }
        }

        failedObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.failedToPlayToEndTimeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleFailure()
            }
        }
    }

    deinit {
        if let backgroundObserver {
            NotificationCenter.default.removeObserver(backgroundObserver)
        }
        if let foregroundObserver {
            NotificationCenter.default.removeObserver(foregroundObserver)
        }
        if let failedObserver {
            NotificationCenter.default.removeObserver(failedObserver)
        }
    }

    func attach(
        to view: CanvasPlayerUIView,
        url: URL,
        isPlaying: Bool
    ) {
        self.view = view
        update(url: url, isPlaying: isPlaying)
    }

    func update(url: URL, isPlaying: Bool) {
        self.isPlaying = isPlaying

        if currentURL != url {
            rebuild(url: url)
        }

        if isPlaying,
           UIApplication.shared.applicationState == .active {
            player?.play()
        } else {
            player?.pause()
        }
    }

    func detach() {
        readyObservation?.invalidate()
        readyObservation = nil
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        player?.pause()
        view?.playerLayer.player = nil
        player = nil
        currentURL = nil
    }

    private func handleFailure() {
        guard !didReportFailure else { return }
        didReportFailure = true
        if let url = currentURL {
            CanvasPlayerPreloader.shared.invalidate(url: url)
        }
        detach()
        onPlaybackFailed()
    }

    private func rebuild(url: URL) {
        detach()
        didReportFirstFrame = false
        didReportFailure = false

        let player = CanvasPlayerPreloader.shared.player(for: url)
        self.player = player
        self.currentURL = url

        view?.playerLayer.player = player
        view?.playerLayer.videoGravity = .resizeAspectFill

        readyObservation = view?.playerLayer.observe(
            \.isReadyForDisplay,
            options: [.initial, .new]
        ) { [weak self] layer, _ in
            guard layer.isReadyForDisplay else { return }

            Task { @MainActor [weak self] in
                guard let self, !didReportFirstFrame, !didReportFailure else { return }
                didReportFirstFrame = true
                onFirstFrame()
            }
        }

        if let item = player.currentItem {
            itemStatusObservation = item.observe(
                \.status,
                options: [.initial, .new]
            ) { [weak self] observedItem, _ in
                guard observedItem.status == .failed else { return }
                Task { @MainActor [weak self] in
                    self?.handleFailure()
                }
            }
        }

        if isPlaying,
           UIApplication.shared.applicationState == .active {
            player.play()
        }
    }
}
