// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// Answer of `POST https://listenbrainz.org/artist/{mbid}/`.
///
/// The endpoint returns everything the artist page shows; Luma reads only `similarArtists`.
nonisolated struct LBSimilarArtistsResponse: Decodable, Sendable {
    let similarArtists: LBSimilarArtistsPayload
}

/// The `similarArtists` object. Entries that cannot be decoded are skipped, so one bad entry
/// does not cost the rest of the list.
nonisolated struct LBSimilarArtistsPayload: Decodable, Sendable {
    let artists: [LBSimilarArtistDTO]

    private enum CodingKeys: String, CodingKey {
        case artists
    }

    init(from decoder: any Decoder) throws {
        let keyed = try decoder.container(keyedBy: CodingKeys.self)
        let slots = try keyed.decode([LBLenientArtistSlot].self, forKey: .artists)
        artists = slots.compactMap { $0.artist }
    }
}

/// Decodes one array element, keeping `nil` instead of failing when the element is malformed
/// (for example when a required field is missing).
private nonisolated struct LBLenientArtistSlot: Decodable, Sendable {
    let artist: LBSimilarArtistDTO?

    nonisolated init(from decoder: any Decoder) throws {
        artist = try? LBSimilarArtistDTO(from: decoder)
    }
}

/// One similar artist as ListenBrainz describes it.
nonisolated struct LBSimilarArtistDTO: Decodable, Sendable {
    let artistMbid: String
    let name: String
    let comment: String?
    let score: Int?

    enum CodingKeys: String, CodingKey {
        case artistMbid = "artist_mbid"
        case name
        case comment
        case score
    }
}
