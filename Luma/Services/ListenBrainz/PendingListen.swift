// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// A finished listen that could not be sent and waits in the offline queue.
///
/// The queue is saved as a JSON array under Application Support (not Documents or Caches), so
/// the property names below are also the keys on disk. The type is `nonisolated` so that its
/// `Codable` conformance can be used from actors and tests despite the module's MainActor default.
nonisolated struct PendingListen: Equatable, Codable, Sendable {
    let listenedAt: Int
    let trackName: String
    let artistName: String
    let releaseName: String?
    /// Track length in milliseconds, sent with the import like live submissions do.
    /// Optional because queue files written by older builds do not have it.
    let durationMs: Int?
}
