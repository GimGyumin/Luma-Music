// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// An album suggested to the user, such as a fresh release from ListenBrainz.
/// `id` is the release group MBID when the source provides one.
struct AlbumRecommendation: Hashable, Equatable, Sendable {
    let id: String?
    let title: String
    let artistName: String
    let releaseDate: Date?
    let coverArtURL: URL?
    let inLibrary: Bool
}
