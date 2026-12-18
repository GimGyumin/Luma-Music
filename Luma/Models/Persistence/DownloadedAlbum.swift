// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftData

/// An album the user chose to download in full, with the details needed to show it offline.
@Model
final class DownloadedAlbum {
    var id: UUID
    var albumId: String
    var serverId: UUID
    var name: String
    var artist: String?
    /// Tracks that actually reached disk; lower than `totalTracksCount` when some downloads failed.
    var tracksCount: Int
    /// How many tracks the album had when the download was requested.
    var totalTracksCount: Int
    var downloadedAt: Date
    var coverArtId: String?
    /// Cover image location inside Documents/app.luma/, or `nil` when no cover was saved.
    var localCoverArtPath: String?
    /// Songs shown as part of this album; may list an Atmos-only track that the server files under another album.
    var songIds: [String]?

    /// Whether the number of saved tracks matches the album's track total.
    var isComplete: Bool { totalTracksCount == tracksCount }

    init(
        id: UUID = UUID(),
        albumId: String,
        serverId: UUID,
        name: String,
        artist: String? = nil,
        tracksCount: Int,
        totalTracksCount: Int,
        downloadedAt: Date = .now,
        coverArtId: String? = nil,
        localCoverArtPath: String? = nil,
        songIds: [String]? = nil
    ) {
        self.id = id
        self.albumId = albumId
        self.serverId = serverId
        self.name = name
        self.artist = artist
        self.tracksCount = tracksCount
        self.totalTracksCount = totalTracksCount
        self.downloadedAt = downloadedAt
        self.coverArtId = coverArtId
        self.localCoverArtPath = localCoverArtPath
        self.songIds = songIds
    }
}
