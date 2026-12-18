// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.

import Foundation
import SwiftData

/// One real playback occurrence, kept until the user clears it.
///
/// Independent of the queue: replacing, shuffling or clearing the queue never
/// touches these rows. Keyed by the player's listening-session ID, which is
/// stable across seek, pause, reconnect, route changes and gapless preload, so
/// none of those can create a duplicate. Separate from:
/// - `PlaybackEvent` (statistics/Replay; written only after ≥ 30 s, on departure,
///   and only when listening history is enabled),
/// - the server scrobble (threshold rule, server-side),
/// - `PlaybackSession` (resume position).
@Model
final class PlayHistoryEntry {
    #Index<PlayHistoryEntry>([\.serverId, \.playedAt])

    /// Listening-session UUID string.
    @Attribute(.unique) var id: String = ""
    /// Account (`ServerConfig.id`). History never crosses accounts.
    var serverId: UUID = UUID()
    /// Logical song shown to the user.
    var trackId: String = ""
    /// The file actually played (e.g. a Dolby Atmos variant), if different.
    var playedTrackId: String?
    var albumId: String?
    var title: String = ""
    var artist: String?
    var albumTitle: String?
    var coverArtId: String?
    var playedAt: Date = Date.distantPast
    /// Seconds heard so far; updated when the track departs.
    var listenedSeconds: Double = 0
    /// "playing" while current, then "completed" or "skipped".
    var stateRaw: String = PlayHistoryState.playing.rawValue
    /// JSON `DisplayableSong` snapshot, so a history row can be replayed offline
    /// with the metadata it had when it played.
    var songData: Data?

    init(id: String, serverId: UUID, song: DisplayableSong, playedTrackId: String?, playedAt: Date) {
        self.id = id
        self.serverId = serverId
        self.trackId = song.id
        self.playedTrackId = playedTrackId == song.id ? nil : playedTrackId
        self.albumId = song.albumId
        self.title = song.title
        self.artist = song.artist
        self.albumTitle = song.albumName
        self.coverArtId = song.effectiveCoverArtId
        self.playedAt = playedAt
        self.songData = try? JSONEncoder().encode(song)
    }
}

nonisolated enum PlayHistoryState: String, Sendable {
    case playing, completed, skipped
}

/// Sendable row for the UI.
nonisolated struct PlayHistoryItem: Identifiable, Hashable, Sendable {
    let id: String
    let song: DisplayableSong
    let playedAt: Date
    let state: PlayHistoryState
}
