// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// An artist who shows up often in a playlist, listed in the playlist's "Featured Artists" row.
///
/// The row only includes artists that carry an `artistId`, because tapping one opens the artist page through
/// `.lumaNavigateToArtist`, which is keyed by that id. The circle shows the cover of one of the artist's
/// tracks; a true artist photo would need a separate `getArtist` request.
struct FeaturedArtist: Identifiable, Hashable, Sendable {
    let id: String          // the artist id used for navigation
    let name: String
    let coverArtId: String?  // cover of the artist's first track in the playlist

    /// The `limit` artists with the most tracks in `songs`; when counts are equal the artist who appears
    /// earlier wins. Songs with no `artistId` or an empty artist name are ignored, since nothing could be
    /// opened for them.
    static func from(_ songs: [DisplayableSong], limit: Int = 6) -> [FeaturedArtist] {
        var tallies: [Tally] = []
        var tallyIndexByArtist: [String: Int] = [:]

        for song in songs {
            guard let artistId = song.artistId, let artistName = song.artist, !artistName.isEmpty else { continue }
            if let index = tallyIndexByArtist[artistId] {
                tallies[index].trackCount += 1
                continue
            }
            // The first song seen for an artist supplies the displayed name and cover.
            let position = tallies.count
            tallyIndexByArtist[artistId] = position
            tallies.append(Tally(
                artist: FeaturedArtist(id: artistId, name: artistName, coverArtId: song.coverArtId),
                trackCount: 1,
                firstPosition: position
            ))
        }

        let ranked = tallies.sorted { lhs, rhs in
            if lhs.trackCount == rhs.trackCount {
                return lhs.firstPosition < rhs.firstPosition
            }
            return lhs.trackCount > rhs.trackCount
        }
        return ranked.prefix(limit).map { $0.artist }
    }

    /// Running track count for one artist while scanning a playlist.
    private struct Tally {
        let artist: FeaturedArtist
        var trackCount: Int
        let firstPosition: Int
    }
}
