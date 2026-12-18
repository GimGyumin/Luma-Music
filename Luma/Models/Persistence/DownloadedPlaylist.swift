// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftData

/// A playlist saved for offline listening, including the order of its songs.
@Model
final class DownloadedPlaylist {
    var id: UUID
    var playlistId: String
    var serverId: UUID
    var name: String
    var comment: String?
    /// Tracks that actually reached disk.
    var tracksCount: Int
    /// How many tracks the playlist had when the download was requested.
    var totalTracksCount: Int
    var downloadedAt: Date
    var coverArtId: String?
    /// Cover image location inside Documents/app.luma/.
    var localCoverArtPath: String?
    /// Song ids in playlist order, used to rebuild the queue when playing offline.
    var songIds: [String] = []

    /// Whether the number of saved tracks matches the playlist's track total.
    var isComplete: Bool { totalTracksCount == tracksCount }

    init(
        id: UUID = UUID(),
        playlistId: String,
        serverId: UUID,
        name: String,
        comment: String? = nil,
        tracksCount: Int,
        totalTracksCount: Int,
        downloadedAt: Date = .now,
        coverArtId: String? = nil,
        localCoverArtPath: String? = nil,
        songIds: [String] = []
    ) {
        self.id = id
        self.playlistId = playlistId
        self.serverId = serverId
        self.name = name
        self.comment = comment
        self.tracksCount = tracksCount
        self.totalTracksCount = totalTracksCount
        self.downloadedAt = downloadedAt
        self.coverArtId = coverArtId
        self.localCoverArtPath = localCoverArtPath
        self.songIds = songIds
    }
}
