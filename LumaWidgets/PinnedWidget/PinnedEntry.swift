// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import WidgetKit

/// What the Pinned widget draws at one point in time.
nonisolated struct PinnedEntry: TimelineEntry {
    let date: Date
    let items: [SharedPinnedItem]
    /// Decoded covers, looked up by each item's coverArtFilename (for example "abc123.jpg").
    let coverImages: [String: PlatformImage]

    /// Sample content for the widget gallery and redacted placeholders.
    static var placeholder: PinnedEntry {
        PinnedEntry(date: .now, items: galleryItems, coverImages: [:])
    }

    static var empty: PinnedEntry {
        PinnedEntry(date: .now, items: [], coverImages: [:])
    }

    /// Three artists, then one album by each of them, numbered "p1" through "p6".
    private static var galleryItems: [SharedPinnedItem] {
        let artists = ["10CM", "Michael Jackson", "불빨간사춘기"]
        let albumTitles = ["5.0 (Acoustic)", "Thriller 40", "Merry Go Round - EP"]

        var items: [SharedPinnedItem] = []
        for artist in artists {
            let pinId = "p\(items.count + 1)"
            items.append(SharedPinnedItem(id: pinId, kind: .artist, title: artist, subtitle: nil, coverArtFilename: nil))
        }
        for (albumTitle, artist) in zip(albumTitles, artists) {
            let pinId = "p\(items.count + 1)"
            items.append(SharedPinnedItem(id: pinId, kind: .album, title: albumTitle, subtitle: artist, coverArtFilename: nil))
        }
        return items
    }
}

struct PinnedProvider: TimelineProvider {
    func placeholder(in context: Context) -> PinnedEntry { .placeholder }

    func getSnapshot(in context: Context, completion: @escaping (PinnedEntry) -> Void) {
        let snapshot: PinnedEntry = context.isPreview ? .placeholder : currentEntry()
        completion(snapshot)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PinnedEntry>) -> Void) {
        let entry = currentEntry()
        // The app asks for a reload whenever pins change; this hourly refresh is only a fallback.
        let refreshDate = Date.now.addingTimeInterval(60 * 60)
        completion(Timeline(entries: [entry], policy: .after(refreshDate)))
    }

    private func currentEntry() -> PinnedEntry {
        let pins = savedPins()
        guard !pins.isEmpty else { return .empty }

        // The largest family shows six tiles, so no more pins than that are ever decoded.
        let visiblePins = Array(pins.prefix(6))
        let covers = coverImages(for: visiblePins)
        return PinnedEntry(date: .now, items: visiblePins, coverImages: covers)
    }

    /// Pins the app last wrote to the shared container; empty when nothing is stored or it can't be decoded.
    private func savedPins() -> [SharedPinnedItem] {
        let payload = SharedStorage.read { defaults in
            defaults.data(forKey: SharedStorageKey.pinnedItems.rawValue)
        }
        guard let payload else { return [] }
        return (try? JSONDecoder().decode([SharedPinnedItem].self, from: payload)) ?? []
    }

    /// Decodes covers for the given pins only; decoding one for every pin ran past the widget's memory limit.
    private func coverImages(for pins: [SharedPinnedItem]) -> [String: PlatformImage] {
        var images: [String: PlatformImage] = [:]
        for filename in pins.compactMap(\.coverArtFilename) {
            images[filename] = SharedWidgetData.image(forFilename: filename, maxPixels: SharedWidgetData.tilePixels)
        }
        return images
    }
}
