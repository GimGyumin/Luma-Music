// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import WidgetKit
import ImageIO

enum SharedWidgetData {
    /// Pixel sizes close to what is drawn at 3×. WidgetKit has a tight memory
    /// limit and rejects timelines holding oversized images, which shows up as
    /// blank covers or a widget that stops updating.
    static let heroPixels = 390
    static let rowPixels = 160
    static let tilePixels = 300

    /// Cover art from the shared container, decoded no larger than `maxPixels`.
    /// Returns nil if the file doesn't exist or fails to decode.
    static func image(forFilename filename: String?, maxPixels: Int) -> PlatformImage? {
        guard let filename, let url = SharedStorage.coverArtCacheDirectory?.appendingPathComponent(filename),
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    /// Reads the latest now-playing snapshot, or nil when Luma has not played anything yet.
    static func nowPlayingState() -> SharedNowPlayingState? {
        SharedStorage.read { defaults in
            guard let data = defaults.data(forKey: SharedStorageKey.nowPlayingState.rawValue) else {
                return nil
            }
            return try? JSONDecoder().decode(SharedNowPlayingState.self, from: data)
        }
    }

    static func recentlyPlayed(limit: Int = 8) -> [SharedTrackInfo] {
        SharedStorage.read { defaults in
            guard limit > 0,
                  let data = defaults.data(forKey: SharedStorageKey.recentlyPlayedItems.rawValue),
                  let items = try? JSONDecoder().decode([SharedTrackInfo].self, from: data) else {
                return []
            }
            var seen = Set<String>()
            return items.filter { seen.insert($0.id).inserted }.prefix(limit).map { $0 }
        }
    }
}
