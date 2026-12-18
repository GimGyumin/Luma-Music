// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import AVFoundation
import Combine
import CoreVideo
import OSLog
import SwiftUI
import UIKit

/// Shares geometry with the static artwork and becomes visible only after a decoded frame.
struct MotionArtworkLayer: View {
    let selection: MotionArtworkSelection?
    let allowNetwork: Bool
    var isVisible = true
    var requiresViewportVisibility = true
    var fitsVideo = false
    var onPlaybackStopped: (() -> Void)? = nil
    var onPresentationSize: ((CGSize) -> Void)? = nil
    var onFirstFrameColor: ((AlbumThemeRGB) -> Void)? = nil

    @AppStorage(MotionArtworkSelection.autoplayKey) private var autoplay = true
    @AppStorage(AppleArtworkNetworkAccess.lookupKey) private var appleArtworkLookup = AppleArtworkNetworkAccess.lookupByDefault
    @AppStorage(AppleArtworkNetworkAccess.cellularMotionKey) private var artworkOnCellular = false
    @Environment(\.appContainer) private var container
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.playbackVisualsPresented) private var tabPresented
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    /// Observed so a hot device or a memory warning stops the video loop like every other
    /// decorative motion in the app (a 1080p decode loop is the most expensive of them).
    @State private var governor = PerformanceGovernor.shared
    @State private var inViewport = false
    @State private var isMounted = false
    @State private var playback: MotionArtworkPlayback?
    @State private var frameReady = false
    @State private var frameSampling: Task<Void, Never>?
    @State private var silentFile: LockScreenMotionFile?
    @State private var silentURL: URL?

    private struct LoadID: Equatable {
        let selection: MotionArtworkSelection?
        let cellular: Bool
    }

    private var request: MotionArtworkSelection? {
        guard autoplay, appleArtworkLookup, allowNetwork, phase == .active, !reduceMotion, !lowPower,
              !governor.budget.thermalPressure.requiresBackOff, !governor.budget.isMemoryPressured,
              artworkOnCellular || container?.serverState.isCellularConnection != true,
              tabPresented, isMounted, isVisible, !requiresViewportVisibility || inViewport else { return nil }
        return selection
    }

    var body: some View {
        Color.clear.overlay {
            if #unavailable(iOS 27.0) {
                if request != nil, let silentURL {
                    SilentMotionArtworkSurface(url: silentURL, fitsVideo: fitsVideo) { size, color in
                        guard self.silentURL == silentURL, request != nil else { return }
                        frameReady = true
                        reportPresentationSize(size)
                        if let color { onFirstFrameColor?(color) }
                    } onFailure: {
                        guard self.silentURL == silentURL else { return }
                        stop()
                    }
                    .opacity(frameReady ? 1 : 0)
                }
            }
            if request != nil, let playback {
                MotionArtworkPlayerSurface(player: playback.player, fitsVideo: fitsVideo) { ready in
                    guard ready, request != nil, self.playback === playback, !frameReady else { return }
                    frameReady = true
                    reportPresentationSize(playback.item.presentationSize)
                    Logger(subsystem: "app.luma", category: "MotionArtwork").debug("Motion artwork first frame ready")
                    if let onFirstFrameColor {
                        frameSampling = Task {
                            guard let color = await playback.firstFrameColor(), !Task.isCancelled,
                                  request != nil, self.playback === playback else { return }
                            onFirstFrameColor(color)
                        }
                    }
                }
                .opacity(frameReady ? 1 : 0)
                .onReceive(playback.item.publisher(for: \.presentationSize).receive(on: RunLoop.main)) { size in
                    guard frameReady, self.playback === playback else { return }
                    reportPresentationSize(size)
                }
                .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime,
                                                                 object: playback.item)) { _ in
                    playback.restart()
                }
                .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemFailedToPlayToEndTime,
                                                                 object: playback.item)) { _ in
                    playback.reject()
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onGeometryChange(for: Bool.self) { geometry in
            guard geometry.size.width > 0, geometry.size.height > 0 else { return false }
            guard let viewport = geometry.bounds(of: .scrollView(axis: .vertical)) else { return true }
            let frame = geometry.frame(in: .scrollView(axis: .vertical))
            let visible = frame.intersection(CGRect(origin: .zero, size: viewport.size))
            return !visible.isEmpty && visible.height >= min(frame.height, viewport.height) * 0.15
        } action: { inViewport = $0 }
        .onAppear {
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            isMounted = true
        }
        .onDisappear {
            isMounted = false
            stop()
        }
        // The power-state notification can arrive off the main thread; @State must change on main.
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
            .receive(on: RunLoop.main)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            if lowPower { stop() }
        }
        .onChange(of: request) { _, request in
            if request == nil { stop() }
        }
        .task(id: LoadID(selection: request, cellular: artworkOnCellular)) { [request] in
            guard !Task.isCancelled else { return }
            stop()
            guard let request else { return }
            await play(request)
        }
    }

    private func reportPresentationSize(_ size: CGSize) {
        guard fitsVideo, size.width > 0, size.height > 0 else { return }
        onPresentationSize?(size)
    }

    private func play(_ request: MotionArtworkSelection) async {
        let log = Logger(subsystem: "app.luma", category: "MotionArtwork")
        let urls = await AppleMusicArtworkProvider.shared.motionURLs(for: request)
        if #unavailable(iOS 27.0) {
            for url in urls {
                guard !Task.isCancelled, self.request == request else { return }
                let file = await MotionArtworkFileCache.shared.file(
                    for: url, aspectRatio: nil, allowsCellular: artworkOnCellular)
                guard !Task.isCancelled, self.request == request else { return }
                silentFile = file
                let localURL = await file.fileURL()
                guard !Task.isCancelled, self.request == request else { return }
                if let localURL {
                    silentURL = localURL
                    return
                }
            }
            return
        }
        for url in urls {
            guard !Task.isCancelled, self.request == request else { return }
            do {
                let candidate = try await MotionArtworkPlayback.prepare(
                    url, samplesFirstFrame: onFirstFrameColor != nil, allowsCellular: artworkOnCellular)
                guard !Task.isCancelled, self.request == request else { return }
                playback = candidate
                candidate.start()
                let startup = Task { @MainActor in
                    try await Task.sleep(for: .seconds(12))
                    if playback === candidate, !frameReady { candidate.reject() }
                }
                defer { startup.cancel() }
                await candidate.waitForFailure()
                guard !Task.isCancelled, self.request == request else { return }
                if let error = candidate.item.error as NSError? {
                    log.debug("Motion artwork player failed, code \(error.code, privacy: .public)")
                } else {
                    log.debug("Motion artwork stopped or did not produce a frame")
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, self.request == request else { return }
                if let failure = error as? MotionArtworkPlayback.ValidationFailure {
                    log.debug("Motion artwork rejected: \(failure.rawValue, privacy: .public)")
                } else {
                    log.debug("Motion artwork media loading failed")
                }
            }
            stop()
        }
    }

    private func stop() {
        silentURL = nil
        silentFile = nil
        frameSampling?.cancel()
        frameSampling = nil
        playback?.stop()
        playback = nil
        let hadFrame = frameReady
        frameReady = false
        if hadFrame { onPlaybackStopped?() }
    }
}

@MainActor
final class MotionArtworkPlayback {
    enum ValidationFailure: String, Error {
        case protected, noVideo, hasAudio, notPlayable, invalidDuration
    }

    let item: AVPlayerItem
    let player: AVPlayer
    private let failure = AsyncStream<Void>.makeStream()
    private var status: NSKeyValueObservation?
    private let frameOutput: AVPlayerItemVideoOutput?

    private init(item: AVPlayerItem, samplesFirstFrame: Bool) {
        self.item = item
        if samplesFirstFrame {
            let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            ])
            item.add(output)
            frameOutput = output
        } else {
            frameOutput = nil
        }
        player = AVPlayer()
        player.isMuted = true
        player.allowsExternalPlayback = false
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.actionAtItemEnd = .pause
        player.audiovisualBackgroundPlaybackPolicy = .pauses
        status = item.observe(\.status, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.checkStatus() }
        }
    }

    func start() {
        player.replaceCurrentItem(with: item)
        player.play()
    }

    static func prepare(_ url: URL, samplesFirstFrame: Bool, allowsCellular: Bool = false) async throws -> MotionArtworkPlayback {
        let asset = AVURLAsset(url: url, options: [
            AVURLAssetAllowsCellularAccessKey: allowsCellular,
            AVURLAssetAllowsConstrainedNetworkAccessKey: false,
        ])
        let (isPlayable, isProtected) = try await asset.load(.isPlayable, .hasProtectedContent)
        guard !isProtected else { throw ValidationFailure.protected }
        guard isPlayable else { throw ValidationFailure.notPlayable }
        // HLS has no preloaded AVAsset tracks. The player item's tracks and
        // first decoded frame determine availability after the stream opens.
        if url.pathExtension.lowercased() == "m3u8" {
            let audio = try await asset.loadMediaSelectionGroup(for: .audible)
            guard audio?.options.isEmpty != false else { throw ValidationFailure.hasAudio }
        } else {
            let length = try await asset.load(.duration)
            guard length.seconds.isFinite, length.seconds > 0 else { throw ValidationFailure.invalidDuration }
            guard try await !asset.loadTracks(withMediaType: .video).isEmpty else { throw ValidationFailure.noVideo }
            guard try await asset.loadTracks(withMediaType: .audio).isEmpty else { throw ValidationFailure.hasAudio }
        }
        try Task.checkCancellation()
        let item = AVPlayerItem(asset: asset)
        item.preferredPeakBitRate = 2_500_000
        item.preferredMaximumResolution = CGSize(width: 1080, height: 1440)
        item.preferredForwardBufferDuration = 2
        let playback = MotionArtworkPlayback(item: item, samplesFirstFrame: samplesFirstFrame)
        if #available(iOS 27.0, *) {
            // Finish disconnecting the empty player before attaching any media.
            // Muting output alone can still activate the shared audio session.
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                playback.player.setDisconnectedFromSystemAudio(true) { continuation.resume() }
            }
            if Task.isCancelled {
                playback.stop()
                throw CancellationError()
            }
        }
        return playback
    }

    func firstFrameColor() async -> AlbumThemeRGB? {
        guard let frameOutput else { return nil }
        defer { item.remove(frameOutput) }
        for _ in 0..<8 {
            guard !Task.isCancelled, player.currentItem === item else { return nil }
            let frame = frameOutput.copyPixelBuffer(forItemTime: .zero, itemTimeForDisplay: nil)
                ?? frameOutput.copyPixelBuffer(forItemTime: player.currentTime(), itemTimeForDisplay: nil)
            if let frame, let color = Self.backgroundColor(of: frame) { return color }
            try? await Task.sleep(for: .milliseconds(16))
        }
        return nil
    }

    static func backgroundColor(of frame: CVPixelBuffer) -> AlbumThemeRGB? {
        guard CVPixelBufferGetPixelFormatType(frame) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(frame, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(frame) else { return nil }
        let width = CVPixelBufferGetWidth(frame)
        let height = CVPixelBufferGetHeight(frame)
        let stride = CVPixelBufferGetBytesPerRow(frame)
        let pixels = base.assumingMemoryBound(to: UInt8.self)
        var red = 0, green = 0, blue = 0, count = 0
        // Sample the lower edges where the displayed image blends into the page.
        for y in 9..<16 {
            for x in [0, 1, 2, 13, 14, 15] {
                let offset = (height - 1) * y / 15 * stride + (width - 1) * x / 15 * 4
                blue += Int(pixels[offset])
                green += Int(pixels[offset + 1])
                red += Int(pixels[offset + 2])
                count += 1
            }
        }
        return .init(red: Double(red) / Double(count), green: Double(green) / Double(count),
                     blue: Double(blue) / Double(count))
    }

    func waitForFailure() async {
        for await _ in failure.stream {}
    }

    func reject() {
        player.pause()
        failure.continuation.finish()
    }

    func restart() {
        Task { @MainActor [weak self] in
            guard let self, player.currentItem === item else { return }
            let finished = await player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
            if finished, player.currentItem === item { player.play() }
        }
    }

    private func checkStatus() {
        if item.status == .failed || item.tracks.contains(where: { $0.assetTrack?.mediaType == .audio }) {
            reject()
        }
    }

    func stop() {
        reject()
        status = nil
        player.replaceCurrentItem(with: nil)
    }
}

@MainActor
private final class MotionArtworkLayerBinding {
    private var readiness: NSKeyValueObservation?
    private var observedPlayer: ObjectIdentifier?
    private var onReady: ((Bool) -> Void)?

    func bind(_ layer: AVPlayerLayer, to player: AVPlayer, fitsVideo: Bool, onReady: @escaping (Bool) -> Void) {
        self.onReady = onReady
        let gravity: AVLayerVideoGravity = fitsVideo ? .resizeAspect : .resizeAspectFill
        if layer.videoGravity != gravity { layer.videoGravity = gravity }
        guard layer.player !== player else { return }
        let playerID = ObjectIdentifier(player)
        observedPlayer = playerID
        layer.backgroundColor = nil
        layer.isOpaque = false
        layer.player = player
        readiness = layer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] _, change in
            let ready = change.newValue ?? false
            Task { @MainActor [weak self] in
                guard let self, self.observedPlayer == playerID else { return }
                self.onReady?(ready)
            }
        }
    }
}

private struct MotionArtworkPlayerSurface: UIViewRepresentable {
    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    let player: AVPlayer
    let fitsVideo: Bool
    let onReady: (Bool) -> Void

    func makeCoordinator() -> MotionArtworkLayerBinding { .init() }
    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.isOpaque = false
        view.backgroundColor = .clear
        return view
    }
    func updateUIView(_ view: Surface, context: Context) {
        context.coordinator.bind(view.playerLayer, to: player, fitsVideo: fitsVideo, onReady: onReady)
    }
}
