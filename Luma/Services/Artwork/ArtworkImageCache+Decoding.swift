// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Synchronization
import CryptoKit
import ImageIO
import OSLog
import UIKit

extension ArtworkImageCache {
    /// Whole milliseconds elapsed since `start`, for decode timing logs.
    nonisolated static func elapsedMilliseconds(since start: CFAbsoluteTime) -> Int {
        Int((CFAbsoluteTimeGetCurrent() - start) * 1000)
    }

    /// Larger pixel side of an encoded image, read from its header without decoding.
    nonisolated static func sourcePixelMaxDimension(of data: Data) -> Int? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return max(width, height)
    }

    nonisolated static func imageUTIHint(for data: Data) -> String {
        guard data.count >= 4 else { return "unknown" }
        if data[0] == 0xFF, data[1] == 0xD8 { return "jpeg" }
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if data.starts(with: [0x47, 0x49, 0x46]) { return "gif" }
        if data.count >= 12,
           data.starts(with: [0x52, 0x49, 0x46, 0x46]),
           data[8] == 0x57, data[9] == 0x45, data[10] == 0x42, data[11] == 0x50 {
            return "webp"
        }
        return "unknown"
    }

    /// Downscale + JPEG encode for a tier — used by PlaylistCoverManager / DownloadService.
    nonisolated static func jpegDataForTier(from data: Data, tier: ArtworkTier) -> Data? {
        guard let image = thumbnailImage(from: data, maxDimension: tier.decodePixels) else {
            return nil
        }
        return image.jpgData(quality: 0.85)
    }

    /// Decodes `data` using `CGImageSourceCreateThumbnailAtIndex`, which only reads the DCT
    /// data needed for the target resolution — dramatically faster than full decode for
    /// high-res covers.
    ///
    /// Never falls back to a full-buffer `PlatformImage(data:)` for large payloads — that
    /// path was responsible for multi-second (10s+) decode stalls on cold cache.
    ///
    /// `nonisolated` so it is callable from `Task.detached` without hopping to MainActor.
    /// Internal (not private) so `CoverArtView`'s local-base fallback decodes identically.
    nonisolated static func thumbnailImage(from data: Data, maxDimension: Int) -> PlatformImage? {
        let trace = DiagnosticsCenter.shared.begin(.artworkDecode)
        var succeeded = false
        defer { trace.finish(succeeded ? .success : .failure) }
        guard !data.isEmpty else { return nil }

        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false,
            kCGImageSourceShouldAllowFloat: false
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return nil
        }

        // Embedded thumbnails are tried first; only when none exists is one built from the full image.
        for forceFromImage in [false, true] {
            let options = thumbnailOptions(maxDimension: maxDimension, forceFromImage: forceFromImage)
            if let rendered = CGImageSourceCreateThumbnailAtIndex(source, 0, options) {
                succeeded = true
                return platformImage(from: rendered)
            }
        }

        // Tiny payloads only — full decode of multi-MB cover art freezes the decode gate for seconds.
        guard data.count < 512_000 else {
            Logger.artworkCache.warning(
                "thumbnailImage: ImageIO thumb failed for \(data.count, privacy: .public) byte payload — skipping full decode"
            )
            DiagnosticsCenter.shared.report(.artworkDecode)
            return nil
        }
        guard let full = PlatformImage(data: data) else {
            DiagnosticsCenter.shared.report(.artworkDecode)
            return nil
        }
        succeeded = true
        return full.resized(maxDimension: CGFloat(maxDimension))
    }

    /// Options for one ImageIO thumbnail attempt. `FromImageAlways` forces a full re-decode
    /// (the cause of multi-second PNG stalls on cold disk hits), so it is only the fallback.
    nonisolated private static func thumbnailOptions(maxDimension: Int, forceFromImage: Bool) -> CFDictionary {
        var options: [CFString: Any] = [:]
        options[kCGImageSourceThumbnailMaxPixelSize] = maxDimension
        let creationKey = forceFromImage
            ? kCGImageSourceCreateThumbnailFromImageAlways
            : kCGImageSourceCreateThumbnailFromImageIfAbsent
        options[creationKey] = true
        options[kCGImageSourceCreateThumbnailWithTransform] = true
        options[kCGImageSourceShouldCacheImmediately] = true
        return options as CFDictionary
    }

    nonisolated private static func platformImage(from cgImage: CGImage) -> PlatformImage {
        UIImage(cgImage: cgImage)
    }
}
