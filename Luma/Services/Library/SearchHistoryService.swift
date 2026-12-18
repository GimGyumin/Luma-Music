// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftData

// The history list renders value snapshots and refreshes only on this service's own notification,
// so saves elsewhere in the app (playback, favourites) never make it fetch again.

/// Recent search destinations per server, kept to the newest fifty, read and written off the main actor.
actor SearchHistoryService {
    nonisolated static let didChange = Notification.Name("lumaSearchHistoryChanged")
    private nonisolated static let retainedEntryCount = 50
    private let container: ModelContainer

    init(container: ModelContainer) {
        self.container = container
    }

    /// Newest entries for `serverId`, fetched and copied here so typing and layout on the main
    /// actor never wait on the store.
    func recent(serverId: String) -> [SearchHistoryRowData] {
        let reader = ModelContext(container)
        reader.autosaveEnabled = false
        var newestFirst = FetchDescriptor<SearchHistoryEntry>(
            predicate: Self.belonging(to: serverId),
            sortBy: [SortDescriptor(\.visitedAt, order: .reverse)]
        )
        newestFirst.fetchLimit = Self.retainedEntryCount
        let rows = (try? reader.fetch(newestFirst)) ?? []
        return rows.map(SearchHistoryRowData.init(entry:))
    }

    func record(itemId: String, itemType: String, displayName: String,
                coverArtId: String?, serverId: String) async {
        let writer = ModelContext(container)
        let key = "\(serverId)_\(itemId)"
        let sameItem = FetchDescriptor<SearchHistoryEntry>(predicate: #Predicate { $0.entryId == key })

        if let revisited = try? writer.fetch(sameItem).first {
            revisited.visitedAt = Date()
        } else {
            let fresh = SearchHistoryEntry(itemId: itemId, itemType: itemType, displayName: displayName,
                                           coverArtId: coverArtId, serverId: serverId)
            writer.insert(fresh)
            dropOverflow(in: writer, serverId: serverId)
        }
        await commit(writer, serverId: serverId)
    }

    func clear(serverId: String) async {
        let writer = ModelContext(container)
        let everything = FetchDescriptor<SearchHistoryEntry>(predicate: Self.belonging(to: serverId))
        guard let doomed = try? writer.fetch(everything) else { return }
        for entry in doomed {
            writer.delete(entry)
        }
        await commit(writer, serverId: serverId)
    }

    // MARK: - Helpers

    private nonisolated static func belonging(to serverId: String) -> Predicate<SearchHistoryEntry> {
        #Predicate<SearchHistoryEntry> { $0.serverId == serverId }
    }

    /// Deletes the oldest entries once the server's history grows past the retained count.
    private func dropOverflow(in context: ModelContext, serverId: String) {
        let oldestFirst = FetchDescriptor<SearchHistoryEntry>(
            predicate: Self.belonging(to: serverId),
            sortBy: [SortDescriptor(\.visitedAt, order: .forward)]
        )
        guard let entries = try? context.fetch(oldestFirst),
              entries.count > Self.retainedEntryCount else { return }
        for stale in entries.dropLast(Self.retainedEntryCount) {
            context.delete(stale)
        }
    }

    /// Saves `context`; only a successful save tells the history list to refresh.
    private func commit(_ context: ModelContext, serverId: String) async {
        guard (try? context.save()) != nil else { return }
        await MainActor.run {
            NotificationCenter.default.post(name: Self.didChange, object: serverId)
        }
    }
}
