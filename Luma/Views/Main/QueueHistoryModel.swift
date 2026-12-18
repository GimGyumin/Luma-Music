// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.

import Foundation
import Observation

/// Pages the durable play history for the queue screen. Loads only the visible
/// page (50 rows) and only when the account's history actually changed.
@Observable @MainActor
final class QueueHistoryModel {
    /// Oldest first, matching the queue's top-to-bottom reading order.
    private(set) var items: [PlayHistoryItem] = []
    private(set) var hasEarlier = false
    private var loadedServerID: UUID?
    private var pages = 1

    func reload(store: PlayHistoryStore, serverId: UUID?) async {
        guard let serverId else { items = []; hasEarlier = false; return }
        if loadedServerID != serverId { pages = 1; loadedServerID = serverId }
        let limit = PlayHistoryStore.pageSize * pages
        // One extra row tells whether an earlier page exists.
        let newestFirst = await store.recent(serverId: serverId, limit: limit + 1)
        guard loadedServerID == serverId else { return }
        hasEarlier = newestFirst.count > limit
        items = Array(newestFirst.prefix(limit).reversed())
    }

    func loadEarlier(store: PlayHistoryStore, serverId: UUID?) async {
        pages += 1
        await reload(store: store, serverId: serverId)
    }

    /// History excludes the occurrence that is still playing (shown as Now Playing).
    func visibleItems(currentTrackID: String?) -> [PlayHistoryItem] {
        guard let last = items.last, last.state == .playing, last.song.id == currentTrackID else { return items }
        return Array(items.dropLast())
    }
}
