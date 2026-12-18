// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftData

/// One listen that counts towards Replay statistics.
///
/// A listen is stored when a track plays to its end (`wasCompleted == true`) or is
/// skipped after at least 30 seconds, in which case `wasCompleted` reflects how far it
/// got. Titles and names are copied in at that moment so the history survives tracks
/// being removed from the server. Models stay inside `StatsService`; other actors get
/// `PlaybackEventDTO` copies.
///
/// Every non-optional property has a default because SwiftData's CloudKit sync requires it.
@Model
final class PlaybackEvent {
    #Index<PlaybackEvent>([\.timestamp], [\.serverId])

    var timestamp: Date = Date()
    var serverId: String = ""

    var id: UUID = UUID()
    var trackId: String = ""
    var trackTitle: String = ""
    var albumId: String?
    var albumTitle: String?
    var artistId: String?
    var artistName: String = ""
    var genre: String?
    var durationListened: TimeInterval = 0
    var trackDuration: TimeInterval = 0
    var wasCompleted: Bool = false

    init(
        id: UUID = UUID(),
        trackId: String,
        trackTitle: String,
        albumId: String?,
        albumTitle: String?,
        artistId: String?,
        artistName: String,
        genre: String?,
        timestamp: Date = Date(),
        durationListened: TimeInterval,
        trackDuration: TimeInterval,
        wasCompleted: Bool,
        serverId: String
    ) {
        self.id = id
        self.trackId = trackId
        self.trackTitle = trackTitle
        self.albumId = albumId
        self.albumTitle = albumTitle
        self.artistId = artistId
        self.artistName = artistName
        self.genre = genre
        self.timestamp = timestamp
        self.durationListened = durationListened
        self.trackDuration = trackDuration
        self.wasCompleted = wasCompleted
        self.serverId = serverId
    }
}
