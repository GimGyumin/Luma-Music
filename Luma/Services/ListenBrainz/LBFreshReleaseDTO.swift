// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// Answer of `GET /1/user/{username}/listen-count`.
///
/// `ListenBrainzClient.validateUsername(_:)` decodes it only to prove that the account exists
/// and that the server answered with JSON (the older `/1/user/{name}` route serves HTML).
nonisolated struct LBListenCountResponse: Decodable, Sendable {
    nonisolated struct Tally: Decodable, Sendable {
        let count: Int64
    }

    let payload: Tally
}

/// Answer of `GET /1/user/{username}/fresh_releases`.
nonisolated struct LBFreshReleasesResponse: Decodable, Sendable {
    nonisolated struct Listing: Decodable, Sendable {
        let releases: [LBFreshReleaseDTO]
    }

    let payload: Listing
}

/// One entry of the fresh releases listing.
///
/// The release date stays a raw string here; `ListenBrainzRecommendationProvider` parses it,
/// so one badly formatted date cannot make the whole listing fail to decode.
nonisolated struct LBFreshReleaseDTO: Decodable, Sendable {
    let artistCreditName: String
    let releaseName: String
    /// Date as sent by the server ("YYYY-MM-DD"), or `nil` when missing.
    let releaseDate: String?
    let releaseGroupMbid: String?
    /// Cover Art Archive image identifier. Stored as 64-bit because values exceed the Int32 range.
    let caaId: Int64?
    /// MBID of the release that holds the Cover Art Archive image named by `caaId`.
    let caaReleaseMbid: String?

    enum CodingKeys: String, CodingKey {
        case artistCreditName = "artist_credit_name"
        case releaseName = "release_name"
        case releaseDate = "release_date"
        case releaseGroupMbid = "release_group_mbid"
        case caaId = "caa_id"
        case caaReleaseMbid = "caa_release_mbid"
    }
}
