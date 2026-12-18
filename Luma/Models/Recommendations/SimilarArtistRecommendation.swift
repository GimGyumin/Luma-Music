// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// An artist suggested as similar to another one. For artists found in the library, `id` and
/// `coverArt` refer to the Subsonic server.
nonisolated struct SimilarArtistRecommendation: Identifiable, Hashable, Equatable, Sendable {
    let id: String
    let name: String
    let coverArt: String?
    let inLibrary: Bool
    /// MusicBrainz ID. Set for results from ListenBrainz; `nil` for results that only Subsonic provided.
    let mbid: String?
}
