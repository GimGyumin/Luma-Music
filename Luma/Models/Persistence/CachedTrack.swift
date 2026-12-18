// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftData

/// An audio file held in the streaming cache, together with enough metadata to list it offline.
@Model
final class CachedTrack {
    var id: UUID
    var songId: String
    var serverId: UUID
    var filePath: String        // path inside Documents/app.luma/audio/
    var fileSize: Int64
    var mimeType: String
    var transferIdentity: Data?
    // Labels recorded when the file entered the cache. All optional, which lets
    // older stores pick them up without a schema version bump.
    var title: String?
    var artist: String?
    var artistId: String?
    var albumId: String?
    var album: String?
    var trackNumber: Int?
    var discNumber: Int?
    var durationSeconds: Int?
    var coverArtId: String?
    var genre: String?
    var year: Int?
    var audioFormat: String?
    /// Distinguishes files the user asked to keep from entries the cache manages on its own.
    var isPinned: Bool?
    var cachedAt: Date
    /// When the file was last played or served from the cache. Optional for the same migration reason;
    /// readers fall back to `cachedAt` when it is missing.
    var lastAccessedAt: Date?

    init(
        id: UUID = UUID(),
        songId: String,
        serverId: UUID,
        filePath: String,
        fileSize: Int64,
        mimeType: String,
        cachedAt: Date = .now,
        lastAccessedAt: Date? = nil
    ) {
        self.id = id
        self.songId = songId
        self.serverId = serverId
        self.filePath = filePath
        self.fileSize = fileSize
        self.mimeType = mimeType
        self.cachedAt = cachedAt
        // A new entry counts as accessed at the moment it was cached unless told otherwise.
        self.lastAccessedAt = lastAccessedAt ?? cachedAt
    }
}
