// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftData

/// The play queue as it stood when the app went to the background, restored on the next launch.
/// TODO(v1.x): sync both ways with the server through savePlayQueue / getPlayQueue.
@Model
final class QueueSnapshot {
    var id: UUID
    var serverId: UUID
    var songIds: [String]       // Subsonic song ids in queue order
    var currentIndex: Int
    var positionSeconds: Double
    var savedAt: Date

    init(
        id: UUID = UUID(),
        serverId: UUID,
        songIds: [String],
        currentIndex: Int,
        positionSeconds: Double,
        savedAt: Date = .now
    ) {
        self.id = id
        self.serverId = serverId
        self.songIds = songIds
        self.currentIndex = currentIndex
        self.positionSeconds = positionSeconds
        self.savedAt = savedAt
    }
}
