// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Observation
import OSLog
import SwiftData

/// Shared, observable answer to "is this item pinned?" and "is this item a favorite?" for rows,
/// cells and their menus.
///
/// Before this store every visible row asked SwiftData on its own: a background `ModelContext`
/// per album cell for pins and favorites, one per song row for pins, and a `@Query` per queue row.
/// Here the active account's pins are read once off the main actor and kept as one `Set` per item
/// type; favorites are answered by `FavoriteStore`, which already mirrors every star write and
/// reproduces `MediaIdentityService`'s alias expansion.
///
/// Observation is split per item type — a separate stored set (pins) or revision (favorites) for
/// each — so pinning a song does not invalidate album readers, and starring an album does not
/// invalidate song readers. Rows read the store only from small leaf views (menu labels, the
/// macOS album star), so a change re-renders those leaves, not whole rows.
@Observable
@MainActor
final class LibraryMembershipStore {
    // MARK: Observed state — one property per item type

    private var pinnedSongs: Set<String> = []
    private var pinnedAlbums: Set<String> = []
    private var pinnedArtists: Set<String> = []
    private var pinnedPlaylists: Set<String> = []

    private var songFavoritesRevision: UInt64 = 0
    private var albumFavoritesRevision: UInt64 = 0
    private var artistFavoritesRevision: UInt64 = 0

    // MARK: Bookkeeping

    private struct PinEdit {
        let type: PinnedItemType
        let itemId: String
        let isPinned: Bool
    }

    @ObservationIgnored private let modelContainer: ModelContainer
    @ObservationIgnored private let serverState: ServerState
    @ObservationIgnored private let favoriteStore: FavoriteStore
    /// Account the pin sets belong to. `nil` until the first load for an account completes.
    @ObservationIgnored private(set) var pinsServerID: UUID?
    /// Account whose pins are being read, and the edits made while that read was in flight.
    @ObservationIgnored private var loadingServerID: UUID?
    @ObservationIgnored private var editsDuringLoad: [PinEdit] = []
    @ObservationIgnored private var loadGeneration: UInt64 = 0
    @ObservationIgnored private var loadTask: Task<Void, Never>?

    init(modelContainer: ModelContainer, serverState: ServerState, favoriteStore: FavoriteStore) {
        self.modelContainer = modelContainer
        self.serverState = serverState
        self.favoriteStore = favoriteStore
    }

    // MARK: - Reading

    /// Whether the item is pinned on the active account. A set lookup; never touches SwiftData.
    func isPinned(_ type: PinnedItemType, itemId: String) -> Bool {
        let pinned = pinnedSet(for: type)
        guard isPinStateCurrent else { return false }
        return pinned.contains(itemId)
    }

    /// True once the pin sets describe the active account, so a caller may skip its own fetch.
    var isPinStateCurrent: Bool {
        guard !serverState.isSigningOut, let sid = serverState.activeServer?.id else { return false }
        return sid == pinsServerID
    }

    /// Whether the item is starred on the active account, resolving media-identity aliases the
    /// same way `FavoritesService.isFavorite` does. Observes only this item type's revision.
    func isFavorite(_ type: FavoriteType, itemId: String) -> Bool {
        _ = favoritesRevision(for: type)
        guard let sid = serverState.activeServer?.id else { return false }
        return favoriteStore.isFavorite(serverId: sid, itemType: type.rawValue, itemId: itemId)
    }

    // MARK: - Pin updates

    /// Records a pin or unpin the service just saved, without re-reading the table.
    func pinDidChange(_ type: PinnedItemType, itemId: String, isPinned: Bool, serverId: UUID) {
        if loadingServerID == serverId {
            editsDuringLoad.append(PinEdit(type: type, itemId: itemId, isPinned: isPinned))
        }
        guard pinsServerID == serverId else { return }
        apply(PinEdit(type: type, itemId: itemId, isPinned: isPinned))
    }

    /// Reads the active account's pins off the main actor and installs them.
    func reloadPins() {
        loadTask?.cancel()
        loadGeneration &+= 1
        let generation = loadGeneration
        guard let sid = serverState.activeServer?.id, !serverState.isSigningOut else {
            loadingServerID = nil
            editsDuringLoad = []
            installPins([:], serverId: nil)
            return
        }
        loadingServerID = sid
        editsDuringLoad = []
        let container = modelContainer
        loadTask = Task { [weak self] in
            let rows = await Task.detached(priority: .utility) {
                Self.readPins(in: container, serverId: sid)
            }.value
            guard let self, !Task.isCancelled, generation == self.loadGeneration,
                  self.serverState.activeServer?.id == sid else { return }
            var sets = rows
            for edit in self.editsDuringLoad {
                let key = edit.type
                if edit.isPinned { sets[key, default: []].insert(edit.itemId) }
                else { sets[key]?.remove(edit.itemId) }
            }
            self.loadingServerID = nil
            self.editsDuringLoad = []
            self.installPins(sets, serverId: sid)
        }
    }

    // MARK: - Favorite updates

    /// Called on the main actor right after `FavoritesService` hands a write to `FavoriteStore`
    /// (star, unstar, rollback) or replaces its scopes after a server sync (`nil`: every type).
    func favoritesDidChange(_ type: FavoriteType?) {
        guard let type else {
            FavoriteType.allCases.forEach(bumpFavorites)
            return
        }
        bumpFavorites(type)
    }

    // MARK: - Account changes

    /// The active account changed (sign-in, switch, sign-out): drop the previous account's pins at
    /// once, read the new account's, and refresh favorite readers after the snapshot is warm.
    func activeServerDidChange() {
        installPins([:], serverId: nil)
        reloadPins()
        let store = favoriteStore
        Task { [weak self] in
            // A reset `FavoriteStore` reloads lazily on the first lookup; warm it off the main
            // actor so that first lookup is a set lookup instead of a fetch in a view body.
            await Task.detached(priority: .utility) { await store.warmUpIfNeeded() }.value
            self?.favoritesDidChange(nil)
        }
    }

    // MARK: - Private

    private func pinnedSet(for type: PinnedItemType) -> Set<String> {
        switch type {
        case .song: pinnedSongs
        case .album: pinnedAlbums
        case .artist: pinnedArtists
        case .playlist: pinnedPlaylists
        }
    }

    private func favoritesRevision(for type: FavoriteType) -> UInt64 {
        switch type {
        case .song: songFavoritesRevision
        case .album: albumFavoritesRevision
        case .artist: artistFavoritesRevision
        }
    }

    private func bumpFavorites(_ type: FavoriteType) {
        switch type {
        case .song: songFavoritesRevision &+= 1
        case .album: albumFavoritesRevision &+= 1
        case .artist: artistFavoritesRevision &+= 1
        }
    }

    private func apply(_ edit: PinEdit) {
        var set = pinnedSet(for: edit.type)
        let changed = edit.isPinned ? set.insert(edit.itemId).inserted : set.remove(edit.itemId) != nil
        guard changed else { return }
        assign(set, to: edit.type)
    }

    private func installPins(_ sets: [PinnedItemType: Set<String>], serverId: UUID?) {
        pinsServerID = serverId
        for type in PinnedItemType.allCases {
            let set = sets[type] ?? []
            // Assign only what changed, so readers of an untouched type are not invalidated.
            if pinnedSet(for: type) != set { assign(set, to: type) }
        }
    }

    private func assign(_ set: Set<String>, to type: PinnedItemType) {
        switch type {
        case .song: pinnedSongs = set
        case .album: pinnedAlbums = set
        case .artist: pinnedArtists = set
        case .playlist: pinnedPlaylists = set
        }
    }

    private nonisolated static func readPins(in container: ModelContainer, serverId: UUID) -> [PinnedItemType: Set<String>] {
        let context = ModelContext(container)
        let sid = serverId
        let rows: [PinnedItem]
        do {
            rows = try context.fetch(FetchDescriptor<PinnedItem>(predicate: #Predicate { $0.serverId == sid }))
        } catch {
            Logger.pin.error("Pin snapshot read failed: \(error.logSummary, privacy: .public)")
            return [:]
        }
        var sets: [PinnedItemType: Set<String>] = [:]
        for row in rows {
            guard let type = PinnedItemType(rawValue: row.itemType) else { continue }
            sets[type, default: []].insert(row.itemId)
        }
        return sets
    }
}
