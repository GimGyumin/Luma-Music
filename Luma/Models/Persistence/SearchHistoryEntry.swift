// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftData

/// An album or artist the user opened from Search, listed again under recent searches.
@Model
final class SearchHistoryEntry {
    @Attribute(.unique) var entryId: String  // server id and item id joined by "_"
    var itemId: String
    var itemType: String        // either "album" or "artist"
    var displayName: String
    var coverArtId: String?
    var serverId: String        // UUID kept as text so #Predicate comparisons work
    var visitedAt: Date

    init(
        itemId: String,
        itemType: String,
        displayName: String,
        coverArtId: String?,
        serverId: String
    ) {
        self.entryId = Self.historyKey(serverId: serverId, itemId: itemId)
        self.itemId = itemId
        self.itemType = itemType
        self.displayName = displayName
        self.coverArtId = coverArtId
        self.serverId = serverId
        self.visitedAt = .now
    }

    /// One entry per item and server; visiting the same item again reuses this key.
    nonisolated private static func historyKey(serverId: String, itemId: String) -> String {
        serverId + "_" + itemId
    }
}
