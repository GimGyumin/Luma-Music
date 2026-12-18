// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import WidgetKit

/// One snapshot for both playback widgets (Now Playing and Recently Played), so
/// two widgets on the same screen can never show different songs or states.
nonisolated struct RecentEntry: TimelineEntry {
    let date: Date
    /// The hero: the current track, or the latest play when nothing is loaded.
    let featured: SharedTrackInfo?
    /// True when `featured` is the player's current track.
    let isCurrent: Bool
    let isPlaying: Bool
    let featuredImage: PlatformImage?
    let palette: WidgetArtworkPalette
    /// Earlier plays, never repeating the hero.
    let rows: [SharedTrackInfo]
    let rowImages: [String: PlatformImage]

    static var placeholder: RecentEntry {
        let items = [
            SharedTrackInfo(id: "r1", title: "October Archive", artist: "불빨간사춘기", albumID: nil, coverArtFilename: nil, serverID: nil, coverArtId: nil),
            SharedTrackInfo(id: "r2", title: "ICN > YVR", artist: "BIG Naughty", albumID: nil, coverArtFilename: nil, serverID: nil, coverArtId: nil),
            SharedTrackInfo(id: "r3", title: "노스탤지어 - Single", artist: "BIG Naughty", albumID: nil, coverArtFilename: nil, serverID: nil, coverArtId: nil),
            SharedTrackInfo(id: "r4", title: "여름이잖아 (feat. 마크) - Single", artist: "BIG Naughty", albumID: nil, coverArtFilename: nil, serverID: nil, coverArtId: nil)
        ]
        return RecentEntry(date: Date(), featured: items[0], isCurrent: true, isPlaying: true,
                           featuredImage: nil, palette: .neutral, rows: Array(items.dropFirst()), rowImages: [:])
    }

    static var empty: RecentEntry {
        RecentEntry(date: Date(), featured: nil, isCurrent: false, isPlaying: false,
                    featuredImage: nil, palette: .neutral, rows: [], rowImages: [:])
    }

    func image(for item: SharedTrackInfo) -> PlatformImage? {
        item.coverArtFilename.flatMap { rowImages[$0] }
    }

    var featuredLabel: String {
        isCurrent ? WidgetChrome.nowPlaying : WidgetChrome.recentlyPlayed
    }
}

struct RecentProvider: TimelineProvider {
    func placeholder(in context: Context) -> RecentEntry { .placeholder }

    func getSnapshot(in context: Context, completion: @escaping (RecentEntry) -> Void) {
        completion(context.isPreview ? .placeholder : makeEntry(rowLimit: Self.rowLimit(context.family)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<RecentEntry>) -> Void) {
        let entry = makeEntry(rowLimit: Self.rowLimit(context.family))
        // The app reloads on every change. Frequent timed refreshes would spend the
        // day's reload budget and make the system delay the ones that matter, so
        // the timer is only a safety net — sooner while a cover is still missing.
        let missingCover = entry.featured?.coverArtFilename != nil && entry.featuredImage == nil
        let delay: TimeInterval = missingCover ? 15 * 60 : 60 * 60
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(delay))))
    }

    static func rowLimit(_ family: WidgetFamily) -> Int {
        switch family {
        case .systemSmall, .systemMedium: 0
        case .systemLarge: 3
        default: 6
        }
    }

    private func makeEntry(rowLimit: Int) -> RecentEntry {
        let items = SharedWidgetData.recentlyPlayed(limit: 10)
        let state = SharedWidgetData.nowPlayingState()
        guard let featured = state?.track ?? items.first else { return .empty }
        let featuredImage = SharedWidgetData.image(forFilename: featured.coverArtFilename,
                                                   maxPixels: SharedWidgetData.heroPixels)
        let rows = Array(items.filter { $0.id != featured.id }.prefix(rowLimit))
        var rowImages: [String: PlatformImage] = [:]
        for case let filename? in rows.map(\.coverArtFilename) {
            rowImages[filename] = SharedWidgetData.image(forFilename: filename, maxPixels: SharedWidgetData.rowPixels)
        }
        return RecentEntry(
            date: Date(),
            featured: featured,
            isCurrent: state?.track != nil,
            isPlaying: state?.track != nil && state?.isPlaying == true,
            featuredImage: featuredImage,
            palette: WidgetArtworkPalette(image: featuredImage),
            rows: rows,
            rowImages: rowImages
        )
    }
}
