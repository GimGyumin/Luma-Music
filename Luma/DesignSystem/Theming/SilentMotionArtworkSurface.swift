// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import AVFoundation
import CoreVideo
import UIKit
import SwiftUI

/// Decodes video samples from a local silent file without creating a system media player.
private actor SilentMotionArtworkDecoder {
    let presentationSize: CGSize
    let duration: Double
    private let asset: AVURLAsset
    private let track: AVAssetTrack
    private var reader: AVAssetReader?
    private var output: AVAssetReaderTrackOutput?

    private init(asset: AVURLAsset, track: AVAssetTrack, size: CGSize, duration: Double) {
        self.asset = asset
        self.track = track
        presentationSize = size
        self.duration = duration
    }

    static func open(_ url: URL) async throws -> SilentMotionArtworkDecoder {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw URLError(.cannotDecodeContentData)
        }
        let (size, duration) = try await (track.load(.naturalSize), asset.load(.duration))
        return .init(asset: asset, track: track, size: size, duration: duration.seconds)
    }

    func restart() throws {
        reader?.cancelReading()
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw URLError(.cannotDecodeContentData) }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? URLError(.cannotDecodeContentData) }
        self.reader = reader
        self.output = output
    }

    func next() throws -> sending CMSampleBuffer? {
        guard let sample = output?.copyNextSampleBuffer() else {
            if let error = reader?.error { throw error }
            return nil
        }
        sample.sampleAttachments[0][.displayImmediately] = true
        return sample
    }

    func stop() {
        reader?.cancelReading()
        output = nil
        reader = nil
    }
}

@available(iOS, introduced: 18.6, obsoleted: 27.0)
struct SilentMotionArtworkSurface: UIViewRepresentable {
    let url: URL
    let fitsVideo: Bool
    let onFrame: (CGSize, AlbumThemeRGB?) -> Void
    let onFailure: () -> Void

    func makeUIView(context: Context) -> Surface { Surface() }

    func updateUIView(_ view: Surface, context: Context) {
        view.videoLayer.videoGravity = fitsVideo ? .resizeAspect : .resizeAspectFill
        view.play(url, onFrame: onFrame, onFailure: onFailure)
    }

    static func dismantleUIView(_ view: Surface, coordinator: ()) { view.stop() }

    final class Surface: UIView {
        override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
        var videoLayer: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }
        private var current: URL?
        private var task: Task<Void, Never>?

        func play(_ url: URL, onFrame: @escaping (CGSize, AlbumThemeRGB?) -> Void,
                  onFailure: @escaping () -> Void) {
            guard current != url else { return }
            stop()
            current = url
            task = Task { [weak self] in
                do {
                    let decoder = try await SilentMotionArtworkDecoder.open(url)
                    await self?.render(decoder, onFrame: onFrame, onFailure: onFailure)
                    await decoder.stop()
                } catch {
                    if !Task.isCancelled { onFailure() }
                }
            }
        }

        private func render(_ decoder: SilentMotionArtworkDecoder,
                            onFrame: (CGSize, AlbumThemeRGB?) -> Void, onFailure: () -> Void) async {
            let renderer = videoLayer.sampleBufferRenderer
            let clock = ContinuousClock()
            var ready = false
            do {
                while !Task.isCancelled {
                    try await decoder.restart()
                    let start = clock.now
                    var firstTimestamp: Double?
                    var lastEnqueued = -1.0
                    while let sample = try await decoder.next() {
                        let timestamp = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                        guard timestamp.isFinite else { continue }
                        if firstTimestamp == nil { firstTimestamp = timestamp }
                        let seconds = max(0, timestamp - (firstTimestamp ?? timestamp))
                        let frameRate = PerformanceGovernor.shared.budget.artworkFramesPerSecond
                        guard seconds - lastEnqueued >= (1.0 / Double(frameRate + 2)) else { continue }
                        try await clock.sleep(until: start.advanced(by: .seconds(seconds)), tolerance: .milliseconds(4))
                        try Task.checkCancellation()
                        guard renderer.isReadyForMoreMediaData else { continue }
                        renderer.enqueue(sample)
                        lastEnqueued = seconds
                        if !ready {
                            ready = true
                            let color = CMSampleBufferGetImageBuffer(sample)
                                .flatMap { MotionArtworkPlayback.backgroundColor(of: $0) }
                            onFrame(decoder.presentationSize, color)
                        }
                    }
                    guard firstTimestamp != nil else { throw URLError(.cannotDecodeContentData) }
                    try await clock.sleep(until: start.advanced(by: .seconds(decoder.duration)), tolerance: .milliseconds(4))
                }
            } catch {
                if !Task.isCancelled { onFailure() }
            }
        }

        func stop() {
            task?.cancel()
            task = nil
            current = nil
            videoLayer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
        }
    }
}
