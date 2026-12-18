// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic

/// How the artist list is ordered; stored through `@AppStorage("luma.artistSort")`.
/// `ArtistID3` has no date field, so a "recently added" order would need another request. Only
/// alphabetical and album-count orders are offered.
nonisolated enum ArtistSort: String, CaseIterable, Sendable {
    case name
    case albumCount

    /// Menu title for this ordering.
    var label: String { menuAppearance.title }

    /// SF Symbol shown beside `label`.
    var systemImage: String { menuAppearance.symbol }

    private var menuAppearance: (title: String, symbol: String) {
        switch self {
        case .name: ("Name", "textformat")
        case .albumCount: ("Album Count", "square.stack")
        }
    }

    func sorted(_ artists: [ArtistID3]) -> [ArtistID3] {
        switch self {
        case .name:
            return artists.sorted(by: Self.nameComesFirst)
        case .albumCount:
            return artists.sorted { lhs, rhs in
                let lhsAlbums = lhs.albumCount ?? 0
                let rhsAlbums = rhs.albumCount ?? 0
                // Larger discographies lead; equal counts fall back to the alphabetical order.
                guard lhsAlbums == rhsAlbums else { return lhsAlbums > rhsAlbums }
                return Self.nameComesFirst(lhs, rhs)
            }
        }
    }

    private static func nameComesFirst(_ lhs: ArtistID3, _ rhs: ArtistID3) -> Bool {
        alphabeticalKey(for: lhs).localizedStandardCompare(alphabeticalKey(for: rhs)) == .orderedAscending
    }

    /// Translated name when the title index has one, then the server's `sortName`, then the raw name.
    private static func alphabeticalKey(for artist: ArtistID3) -> String {
        if let translated = LocalizedTitleIndex.translatedArtist(artist.name) {
            return translated
        }
        return artist.sortName ?? artist.name
    }
}
