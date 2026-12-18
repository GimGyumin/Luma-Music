// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftData
import OSLog

@MainActor
final class PinService: PinServiceProtocol {
    /// Private context for every pin read and write on the main actor (see `init`).
    private let pinContext: ModelContext
    private let container: ModelContainer
    private let serverState: ServerState
    /// How many items a single account may keep pinned at once.
    private static let pinCapacity = 6
    private var widgetSync: WidgetSyncService?
    /// Shared row-facing pin sets; told about every pin and unpin this service saves.
    private weak var membershipStore: LibraryMembershipStore?

    init(modelContainer: ModelContainer, serverState: ServerState) {
        self.serverState = serverState
        self.container = modelContainer
        // Isolated background context — NOT mainContext. Using mainContext here
        // caused every pin/unpin to call mainContext.save(), which triggered
        // @Query<SearchHistoryEntry> to re-evaluate and re-apply all @Model
        // property setters, producing a cascade of 40+ observation fires per
        // pin action. Background context saves notify the store coordinator
        // but do not directly flush the main context, decoupling pin writes
        // from the search history @Query.
        let isolatedContext = ModelContext(modelContainer)
        isolatedContext.autosaveEnabled = false
        pinContext = isolatedContext
    }

    func setWidgetSyncService(_ service: WidgetSyncService) {
        self.widgetSync = service
    }

    func setMembershipStore(_ store: LibraryMembershipStore) {
        membershipStore = store
    }

    // MARK: - Helpers

    /// The account whose pins may be touched right now; nil with no server or mid sign-out.
    private var writableServerID: UUID? {
        guard let server = serverState.activeServer?.id, !serverState.isSigningOut else { return nil }
        return server
    }

    /// A one-row request for the pin of `typeName`/`itemId` saved under `server`.
    private func singlePinRequest(server: UUID, typeName: String, itemId: String) -> FetchDescriptor<PinnedItem> {
        var request = FetchDescriptor<PinnedItem>(predicate: #Predicate { pin in
            pin.serverId == server && pin.itemType == typeName && pin.itemId == itemId
        })
        request.fetchLimit = 1
        return request
    }

    /// Every pin saved under `server`, optionally in display order.
    private func pinsRequest(server: UUID, ordered: Bool = false) -> FetchDescriptor<PinnedItem> {
        FetchDescriptor<PinnedItem>(
            predicate: #Predicate { pin in pin.serverId == server },
            sortBy: ordered ? [SortDescriptor(\PinnedItem.sortOrder)] : []
        )
    }

    private func hasMatch(_ request: FetchDescriptor<PinnedItem>) -> Bool {
        let matches = (try? pinContext.fetchCount(request)) ?? 0
        return matches > 0
    }

    /// Hands the widget sync off to its own task so callers never wait on it.
    private func refreshPinnedWidget() {
        let sync = widgetSync
        Task { await sync?.syncPinned() }
    }

    // MARK: - Query

    func isPinned(itemType: PinnedItemType, itemId: String) -> Bool {
        // Once the shared sets describe this account, answer from memory (and let the caller
        // observe the change) instead of fetching on the main actor.
        if let membershipStore, membershipStore.isPinStateCurrent {
            return membershipStore.isPinned(itemType, itemId: itemId)
        }
        guard let server = writableServerID else { return false }
        return hasMatch(singlePinRequest(server: server, typeName: itemType.rawValue, itemId: itemId))
    }

    func currentPinnedCount() -> Int {
        guard let server = writableServerID else { return 0 }
        let total = try? pinContext.fetchCount(pinsRequest(server: server))
        return total ?? 0
    }

    func isPinnedInBackground(itemType: PinnedItemType, itemId: String) async -> Bool {
        guard let sid = serverState.activeServer?.id,
              let identity = try? serverState.requestIdentity(for: sid) else { return false }
        let type = itemType.rawValue
        let found = await Task.detached(priority: .utility) { [container] in
            let readContext = ModelContext(container)
            var request = FetchDescriptor<PinnedItem>(predicate: #Predicate {
                $0.serverId == sid && $0.itemType == type && $0.itemId == itemId
            })
            request.fetchLimit = 1
            let rows = try? readContext.fetch(request)
            return rows.map { !$0.isEmpty } ?? false
        }.value
        guard found else { return false }
        return serverState.requestIsCurrent(identity)
    }

    // MARK: - Pin

    func pin(
        itemType: PinnedItemType,
        itemId: String,
        displayName: String,
        displaySubtitle: String,
        coverArtId: String?,
        serverId: UUID
    ) throws {
        _ = try serverState.requestIdentity(for: serverId)
        let typeName = itemType.rawValue
        if hasMatch(singlePinRequest(server: serverId, typeName: typeName, itemId: itemId)) { return }

        let position = currentPinnedCount()
        if position >= Self.pinCapacity { throw PinError.limitReached }

        pinContext.insert(PinnedItem(
            itemType: itemType, itemId: itemId,
            displayName: displayName, displaySubtitle: displaySubtitle,
            coverArtId: coverArtId, serverId: serverId, sortOrder: position
        ))
        try pinContext.save()
        membershipStore?.pinDidChange(itemType, itemId: itemId, isPinned: true, serverId: serverId)
        Logger.pin.info("Pinned \(typeName, privacy: .public) \(itemId, privacy: .public) at position \(position, privacy: .public)")
        refreshPinnedWidget()
    }

    // MARK: - Unpin

    func unpin(itemType: PinnedItemType, itemId: String) {
        guard let server = writableServerID else { return }
        let typeName = itemType.rawValue
        let lookup = singlePinRequest(server: server, typeName: typeName, itemId: itemId)
        guard let target = (try? pinContext.fetch(lookup))?.first else { return }
        pinContext.delete(target)

        // Close the gap left behind so positions stay 0..<count.
        let survivors = (try? pinContext.fetch(pinsRequest(server: server, ordered: true))) ?? []
        var position = 0
        for survivor in survivors {
            survivor.sortOrder = position
            position += 1
        }

        let saved = (try? pinContext.save()) != nil
        if saved {
            membershipStore?.pinDidChange(itemType, itemId: itemId, isPinned: false, serverId: server)
        }
        Logger.pin.info("Unpinned \(typeName, privacy: .public) \(itemId, privacy: .public)")
        refreshPinnedWidget()
    }

    // MARK: - Reorder

    func reorder(items: [PinnedItem]) {
        guard let sid = writableServerID else { return }
        let rows = (try? pinContext.fetch(pinsRequest(server: sid))) ?? []
        let byID = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (index, item) in items.filter({ $0.serverId == sid }).enumerated() {
            byID[item.id]?.sortOrder = index
        }
        do {
            try pinContext.save()
        } catch {
            // A failed save keeps the previous order; there is nothing to surface here.
        }
        let movedCount = items.count
        Logger.pin.info("Reordered \(movedCount, privacy: .public) pinned items")
    }
}
