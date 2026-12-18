// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftData

/// Lyrics fetched for one song on one server, kept so they can be shown again without a request.
@Model
final class CachedLyrics {
    @Attribute(.unique) var compositeKey: String  // server UUID and song id, joined by ":"
    var songId: String
    var serverId: UUID
    var jsonPayload: Data  // encoded LyricsList; its Encodable conformance lives in LyricsEncoding.swift
    var fetchedAt: Date

    init(songId: String, serverId: UUID, jsonPayload: Data) {
        self.compositeKey = Self.lookupKey(serverId: serverId, songId: songId)
        self.songId = songId
        self.serverId = serverId
        self.jsonPayload = jsonPayload
        self.fetchedAt = .now
    }

    /// The unique key a cache row is stored and looked up under.
    nonisolated private static func lookupKey(serverId: UUID, songId: String) -> String {
        "\(serverId.uuidString):\(songId)"
    }
}
