// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftData

nonisolated enum PinnedItemType: String, CaseIterable, Sendable {
    case album
    case playlist
    case song
    case artist
}

/// Something the user pinned to Home. A copy of its title, subtitle and cover is stored with it, so the
/// pinned grid can be drawn at launch before any request completes.
@Model
final class PinnedItem {
    @Attribute(.unique) var id: String  // server UUID, type and item id joined by ":"; older formats still load.
    var itemType: String
    var itemId: String
    var pinnedDate: Date
    var sortOrder: Int
    var serverId: UUID
    var displayName: String
    var displaySubtitle: String
    var coverArtId: String?

    init(
        itemType: PinnedItemType,
        itemId: String,
        displayName: String,
        displaySubtitle: String,
        coverArtId: String?,
        serverId: UUID,
        sortOrder: Int
    ) {
        self.id = Self.scopedIdentifier(serverId: serverId, type: itemType, itemId: itemId)
        self.itemType = itemType.rawValue
        self.itemId = itemId
        self.displayName = displayName
        self.displaySubtitle = displaySubtitle
        self.coverArtId = coverArtId
        self.serverId = serverId
        self.sortOrder = sortOrder
        self.pinnedDate = .now
    }

    /// Unique row id; including the server keeps the same item pinned on two servers apart.
    nonisolated private static func scopedIdentifier(serverId: UUID, type: PinnedItemType, itemId: String) -> String {
        [serverId.uuidString, type.rawValue, itemId].joined(separator: ":")
    }
}
