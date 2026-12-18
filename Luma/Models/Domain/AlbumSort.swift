// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic

/// How an album grid is ordered. One setting drives both an artist's discography and the library's album
/// list; its raw value is what `@AppStorage("luma.albumSort")` stores. Ordering is applied locally to albums
/// that have already been fetched, so every screen orders them by exactly the same rule.
nonisolated enum AlbumSort: String, CaseIterable, Sendable {
    case recentlyAdded
    case releaseYear
    case name

    /// Menu title for this ordering.
    var label: String { menuAppearance.title }

    /// SF Symbol shown beside `label`.
    var systemImage: String { menuAppearance.symbol }

    private var menuAppearance: (title: String, symbol: String) {
        switch self {
        case .recentlyAdded: ("Recently Added", "clock")
        case .releaseYear: ("Release Year", "calendar")
        case .name: ("Name", "textformat")
        }
    }

    /// Returns `albums` in this ordering. Albums lacking the relevant field (`created` or `year`) end up last.
    func sorted(_ albums: [AlbumID3]) -> [AlbumID3] {
        switch self {
        case .recentlyAdded:
            let addedOn: (AlbumID3) -> Date = { $0.created ?? .distantPast }
            return albums.sorted { addedOn($0) > addedOn($1) }
        case .releaseYear:
            let releasedIn: (AlbumID3) -> Int = { $0.year ?? .min }
            return albums.sorted { releasedIn($0) > releasedIn($1) }
        case .name:
            return albums.sorted(by: Self.titleComesFirst)
        }
    }

    /// Alphabetical comparison on `localizedSortName`, which favours the server's article-free `sortName`
    /// (so "The …" files under its main word) and falls back to the plain title.
    private static func titleComesFirst(_ lhs: AlbumID3, _ rhs: AlbumID3) -> Bool {
        lhs.localizedSortName.localizedStandardCompare(rhs.localizedSortName) == .orderedAscending
    }
}
