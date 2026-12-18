// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// A plain, `Sendable` copy of one stored listen.
///
/// `PlaybackEvent` models must not leave the actor that fetched them, so listens are
/// handed between actors as this value type, which carries the same fields.
nonisolated struct PlaybackEventDTO: Sendable, Codable {
    /// Matches `PlaybackEvent.id`; new listens get a fresh identifier.
    var id: UUID = UUID()
    let trackId: String
    let trackTitle: String
    let albumId: String?
    let albumTitle: String?
    let artistId: String?
    let artistName: String
    let genre: String?
    let timestamp: Date
    let durationListened: TimeInterval
    let trackDuration: TimeInterval
    let wasCompleted: Bool
    let serverId: String
}
