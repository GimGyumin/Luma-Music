// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import CoreGraphics
import CryptoKit
import AVFoundation
import UIKit
import MediaPlayer
import NowPlaying

/// System-facing cover art. Native motion and synthesized tall stills have distinct asset IDs.
@available(iOS 26.0, *)
enum LockScreenImmersiveArtwork {
    nonisolated struct Prepared: Sendable {
        let preview: UIImage
        let fingerprint: UInt64
        var square = false
        var moving = false
        let videoURL: @Sendable () async -> URL?
        var id: String { "luma-\(moving ? "motion" : "still")-\(square ? "square" : "tall")-\(fingerprint)" }
        var mediaPlayerKey: String { square ? MPNowPlayingInfoProperty1x1AnimatedArtwork : MPNowPlayingInfoProperty3x4AnimatedArtwork }
    }

    nonisolated static func prepare(_ image: UIImage) async -> Prepared? {
        let prepared = await Task.detached(priority: .utility) { () -> (UIImage, UInt64)? in
            guard let cg = image.cgImage, let facts = ArtworkEdgeAnalyzer.analyze(cg),
                  facts.presentationStyle != .standard, facts.isOpaque else { return nil }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            func color(_ packed: Int) -> UIColor {
                UIColor(red: CGFloat((packed >> 16) & 255) / 255,
                        green: CGFloat((packed >> 8) & 255) / 255,
                        blue: CGFloat(packed & 255) / 255, alpha: 1)
            }
            let top = color(facts.packedTopBackground ?? facts.packedBackground)
            let bottom = color(facts.packedBottomBackground ?? facts.packedBackground)
            let preview = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 800), format: format).image { renderer in
                top.setFill()
                renderer.fill(CGRect(x: 0, y: 0, width: 600, height: 800))
                bottom.setFill()
                renderer.fill(CGRect(x: 0, y: 600, width: 600, height: 200))
                image.draw(in: CGRect(x: 0, y: 64, width: 600, height: 600))
                if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: [bottom.withAlphaComponent(0).cgColor, bottom.cgColor] as CFArray,
                    locations: [0, 1]) {
                    renderer.cgContext.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 610),
                        end: CGPoint(x: 0, y: 664), options: [])
                }
            }
            return (preview, facts.fingerprint)
        }.value
        guard let (preview, fingerprint) = prepared else { return nil }
        guard let frame = preview.cgImage else { return nil }
        let still = StillArtworkVideo(image: frame)
        return Prepared(preview: preview, fingerprint: fingerprint) { await still.fileURL() }
    }

    nonisolated static func prepareNativeTall(_ artwork: LoadedAppleArtwork) -> Prepared? {
        guard let frame = artwork.image.cgImage else { return nil }
        let digest = SHA256.hash(data: Data(artwork.resource.frame.template.utf8))
        let fingerprint = digest.prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        let still = StillArtworkVideo(image: frame)
        return Prepared(preview: artwork.image, fingerprint: fingerprint) { await still.fileURL() }
    }

    // Consecutive tracks on the same album share a download. Older Now Playing
    // callbacks also keep their own file alive until the system releases them.
    @MainActor private static var latestMotion: LockScreenMotionFile?

    @MainActor static func cancelMotionDownload() async {
        await latestMotion?.cancelPendingDownload()
    }

    @MainActor static func discardMotionFile() async {
        let file = latestMotion
        latestMotion = nil
        await file?.discard()
    }

    @MainActor static func prepareMotion(_ artwork: LoadedAppleArtwork, url: URL,
                                         allowed: @escaping @MainActor @Sendable () -> Bool) async -> Prepared {
        let square = artwork.resource.kind == .albumSquare
        let ratio = square ? 1.0 : 0.75
        let movie: LockScreenMotionFile
        let cellular = AppleArtworkNetworkAccess.allowsCellularMotion
        if let latestMotion, latestMotion.source == url, latestMotion.aspectRatio == ratio,
           latestMotion.allowsCellular == cellular {
            movie = latestMotion
        } else {
            movie = await MotionArtworkFileCache.shared.file(for: url, aspectRatio: ratio, allowsCellular: cellular)
            latestMotion = movie
        }
        let identity = artwork.resource.frame.template + "|" + url.absoluteString
        let fingerprint = SHA256.hash(data: Data(identity.utf8)).prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        return Prepared(preview: artwork.image, fingerprint: fingerprint, square: square, moving: true) {
            guard await allowed() else { return nil }
            let file = await movie.fileURL()
            return await allowed() ? file : nil
        }
    }

    nonisolated static func make(_ image: UIImage) async -> MPMediaItemAnimatedArtwork? {
        guard let prepared = await prepare(image) else { return nil }
        return mediaPlayer(prepared)
    }

    nonisolated static func mediaPlayer(_ prepared: Prepared) -> MPMediaItemAnimatedArtwork {
        MPMediaItemAnimatedArtwork(artworkID: prepared.id,
            previewImageRequestHandler: { _ in prepared.preview },
            videoAssetFileURLRequestHandler: { _ in await prepared.videoURL() })
    }

    @available(iOS 27.0, *)
    nonisolated static func native(_ prepared: Prepared) -> AnimatedArtwork {
        AnimatedArtwork(id: prepared.id, supportedAspectRatios: [prepared.square ? .square : .tall], preview: { _, _ in
            guard let frame = prepared.preview.cgImage else { throw ArtworkRepresentation.ArtworkRepresentationError.noRepresentationAvailable }
            return try ArtworkRepresentation(cgImage: frame)
        }, video: { _, _ in
            guard let url = await prepared.videoURL() else { throw ArtworkRepresentation.ArtworkRepresentationError.noRepresentationAvailable }
            return url
        })
    }
}

actor StillArtworkVideo {
    let image: CGImage
    private var task: Task<URL?, Never>?
    private let url = FileManager.default.temporaryDirectory.appendingPathComponent("luma-art-\(UUID()).mp4")
    init(image: CGImage) { self.image = image }
    deinit { try? FileManager.default.removeItem(at: url) }

    func fileURL() async -> URL? {
        if let task { return await task.value }
        let task = Task.detached(priority: .utility) { [image, url] in
            await Self.write(image: image, url: url)
        }
        self.task = task
        return await task.value
    }

    nonisolated private static func write(image: CGImage, url: URL) async -> URL? {
        let cg = image
        do {
            let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: 600, AVVideoHeightKey: 800
            ])
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
                sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                    kCVPixelBufferWidthKey as String: 600, kCVPixelBufferHeightKey as String: 800,
                    kCVPixelBufferCGImageCompatibilityKey as String: true,
                    kCVPixelBufferCGBitmapContextCompatibilityKey as String: true])
            guard writer.canAdd(input) else { return nil }
            writer.add(input)
            guard writer.startWriting() else { return nil }
            writer.startSession(atSourceTime: .zero)
            guard let pool = adaptor.pixelBufferPool else { writer.cancelWriting(); return nil }
            var buffer: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
                  let buffer else { writer.cancelWriting(); return nil }
            CVPixelBufferLockBaseAddress(buffer, [])
            guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: 600, height: 800,
                bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue) else {
                CVPixelBufferUnlockBaseAddress(buffer, []); writer.cancelWriting(); return nil
            }
            let canvas = CGRect(x: 0, y: 0, width: 600, height: 800)
            let artwork = AVMakeRect(aspectRatio: CGSize(width: cg.width, height: cg.height), insideRect: canvas)
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fill(canvas)
            context.draw(cg, in: artwork)
            CVPixelBufferUnlockBaseAddress(buffer, [])
            let deadline = ContinuousClock.now + .seconds(5)
            for second in 0..<2 {
                while !input.isReadyForMoreMediaData {
                    guard writer.status == .writing, ContinuousClock.now < deadline, !Task.isCancelled else {
                        writer.cancelWriting(); return nil
                    }
                    try await Task.sleep(for: .milliseconds(10))
                }
                guard adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(second), timescale: 1)) else {
                    writer.cancelWriting(); return nil
                }
            }
            input.markAsFinished()
            writer.endSession(atSourceTime: CMTime(value: 2, timescale: 1))
            await writer.finishWriting()
            return writer.status == .completed ? url : nil
        } catch { return nil }
    }
}
