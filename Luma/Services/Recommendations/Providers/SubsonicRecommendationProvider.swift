// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic
import OSLog

/// Recommendations that come from the Subsonic server itself (getArtistInfo2).
/// The server has no notion of fresh releases, so that list is always empty.
actor SubsonicRecommendationProvider: RecommendationProvider {
    private let library: any LibraryServiceProtocol

    init(libraryService: any LibraryServiceProtocol) {
        library = libraryService
    }

    func similarArtists(toArtistID: String, limit: Int) async throws -> [SimilarArtistRecommendation] {
        let artistInfo = try await library.getArtistInfo(forArtistID: toArtistID, count: limit)
        let related = artistInfo.similarArtist?.prefix(limit) ?? []

        var matches: [SimilarArtistRecommendation] = []
        matches.reserveCapacity(related.count)
        for artist in related {
            let isOwned = await library.findArtist(byName: artist.name) != nil
            let match = SimilarArtistRecommendation(
                id: artist.id,
                name: artist.name,
                coverArt: artist.coverArt,
                inLibrary: isOwned,
                mbid: artist.musicBrainzId
            )
            matches.append(match)
        }

        let ownedCount = matches.reduce(into: 0) { count, match in
            if match.inLibrary { count += 1 }
        }
        Logger.recommendations.debug("[SUBSONIC] similarArtists: \(matches.count, privacy: .public) results (\(ownedCount, privacy: .public) in library) for artistId=\(toArtistID, privacy: .public)")
        return matches
    }

    func freshReleases(limit: Int, daysWindow: Int) async throws -> [AlbumRecommendation] {
        []
    }
}
