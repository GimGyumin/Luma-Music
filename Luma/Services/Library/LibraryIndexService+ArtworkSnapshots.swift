// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import OSLog
import SwiftSonic

/// Lightweight local catalog index for faster search + AI context.
/// Persists songs, artists, albums and playlists per server; search never needs a catalog request.

extension LibraryIndexService {
    var songArtworkSnapshot: [String: String] {
        Dictionary(songs.compactMap { song -> (String, String)? in
            // The album pass already owns the fallback artwork. Queue a track separately
            // only when it actually has its own artwork ID (or has no album to fall back to).
            guard song.explicitCoverArtId != nil || song.albumId == nil else { return nil }
            return ("song:\(song.id)", playbackCoverID(for: song))
        }, uniquingKeysWith: { _, new in new })
    }

    var albumArtworkSnapshot: [String: String] {
        Dictionary(albums.map { ($0.id, $0.coverArtId ?? $0.id) }, uniquingKeysWith: { _, new in new })
    }

    var albumCatalogForArtwork: [AlbumID3] {
        hasUsableIndex ? variants.albums : []
    }
}
