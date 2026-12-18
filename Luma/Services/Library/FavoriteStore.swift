// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import OSLog
import SwiftData

/// In-memory snapshot of the starred items, so "is this a favorite?" is a set lookup instead of a
/// database query.
///
/// `FavoritesService.isFavorite` answers by fetching `FavoriteRecord` and by expanding the item's
/// candidate remote IDs through the identity tables: two whole-table reads per call. A view asks
/// per item — an album grid re-reads once per cell when it appears and again for every cell on
/// every favorite change, and the player's star re-reads on each body pass — so one toggle costs
/// O(visible items) SQLite round-trips on the main thread. This store reads the same tables once
/// and answers from memory on any thread:
///
/// - the answer matches what the query returned, because the alias groups reproduce
///   `MediaIdentityService.candidateRemoteIDs` (current ID, legacy IDs, alias history),
/// - `FavoritesService` hands over the result of its own star, unstar and sync writes, so a toggle
///   never leaves the snapshot behind,
/// - `reset()` on logout keeps a previous account's stars out of the next one.
nonisolated final class FavoriteStore: @unchecked Sendable {
    /// One star table per server and item type — the scope `FavoriteRecord` is queried in.
    private struct Scope: Hashable, Sendable {
        let serverId: UUID
        let itemType: String
    }

    /// Remote-ID alias groups, mirroring `MediaIdentityService`'s candidate expansion.
    private struct Index: Sendable {
        static let maximumAliasDepth = 64

        var aliases: [String: String] = [:]
        var groups: [[String]] = []
        var groupIDs: [String: [Int]] = [:]
        var historicalIDs: [String: [String]] = [:]

        func resolve(_ id: String) -> String {
            var current = id
            var visited = Set<String>()
            for _ in 0..<Self.maximumAliasDepth {
                guard visited.insert(current).inserted, let next = aliases[current], next != current else { break }
                current = next
            }
            return current
        }

        func candidates(_ id: String) -> [String] {
            var result: [String] = []
            var seen = Set<String>()
            func append(_ value: String) {
                if !value.isEmpty, seen.insert(value).inserted { result.append(value) }
            }
            let current = resolve(id)
            append(id)
            append(current)
            for groupID in Set((groupIDs[id] ?? []) + (groupIDs[current] ?? [])).sorted() {
                groups[groupID].forEach(append)
            }
            (historicalIDs[current] ?? []).forEach(append)
            return result
        }

        /// Records IDs the service just proved to be the same item, so a lookup by any of them sees
        /// the row the database holds after the mutation.
        mutating func learn(_ ids: Set<String>) {
            guard ids.count > 1, let first = ids.first else { return }
            let shared = ids.reduce(Set(groupIDs[first] ?? [])) { result, id in
                result.intersection(groupIDs[id] ?? [])
            }
            guard shared.isEmpty else { return }
            let groupID = groups.count
            groups.append(Array(ids))
            for id in ids { groupIDs[id, default: []].append(groupID) }
        }
    }

    private struct Write: Sendable {
        let scope: Scope
        let candidateIDs: [String]
        let starredIDs: Set<String>
    }

    private struct Snapshot {
        var favorites: [Scope: Set<String>] = [:]
        var indexes: [Scope: Index] = [:]
        var isLoaded = false
        /// Writes applied before the first snapshot was loaded. Each one reaches the database before
        /// it reaches the store, so the load that follows sees the row anyway; folding them on top
        /// only keeps a read that started earlier from resurrecting a row this write cleared.
        var unflushedWrites: [Write] = []
        /// Bumped by `reset()`; a load that began for the previous account must not install its rows.
        var epoch: UInt64 = 0

        mutating func apply(_ write: Write) {
            var starred = favorites[write.scope] ?? []
            starred.subtract(write.candidateIDs)
            starred.formUnion(write.starredIDs)
            favorites[write.scope] = starred
            indexes[write.scope, default: Index()].learn(Set(write.candidateIDs))
        }
    }

    private let modelContainer: ModelContainer
    private let lock = NSLock()
    private var snapshot = Snapshot()

    init(modelContainer: ModelContainer) {
        self.modelContainer = modelContainer
    }

    // MARK: - Reading

    /// Whether `itemId` is starred on `serverId`. Safe from any thread.
    ///
    /// The first call after launch performs the one-time read on the calling thread; the container
    /// warms the store off the main actor at launch, so a view body only pays for a set lookup.
    func isFavorite(serverId: UUID, itemType: String, itemId: String) -> Bool {
        loadIfNeeded()
        return lock.withLock {
            let scope = Scope(serverId: serverId, itemType: itemType)
            guard let starred = snapshot.favorites[scope], !starred.isEmpty else { return false }
            let candidates = snapshot.indexes[scope]?.candidates(itemId) ?? [itemId]
            return candidates.contains { starred.contains($0) }
        }
    }

    // MARK: - Loading

    /// Loads the snapshot if nobody has yet. Started off the main actor at launch.
    func warmUpIfNeeded() async {
        loadIfNeeded()
    }

    private func loadIfNeeded() {
        let pending: UInt64? = lock.withLock { snapshot.isLoaded ? nil : snapshot.epoch }
        guard let epoch = pending else { return }
        let fresh = readAll()
        lock.withLock {
            // Another reader may have finished first, and a reset invalidates this read.
            guard !snapshot.isLoaded, snapshot.epoch == epoch else { return }
            var loaded = fresh
            for write in snapshot.unflushedWrites { loaded.apply(write) }
            snapshot.favorites = loaded.favorites
            snapshot.indexes = loaded.indexes
            snapshot.unflushedWrites = []
            snapshot.isLoaded = true
        }
    }

    private func readAll() -> Snapshot {
        let context = ModelContext(modelContainer)
        var fresh = Snapshot()
        let records: [FavoriteRecord]
        do {
            records = try context.fetch(FetchDescriptor<FavoriteRecord>())
        } catch {
            // An unreadable store means "no favorites" for this session only; the next write or
            // sync repairs it. A star check in a view must never fail over it.
            Logger.favorites.error("Favorite snapshot read failed: \(error.logSummary, privacy: .public)")
            return fresh
        }
        var scopes = Set<Scope>()
        for record in records {
            let scope = Scope(serverId: record.serverId, itemType: record.itemType)
            fresh.favorites[scope, default: []].insert(record.itemId)
            scopes.insert(scope)
        }
        for scope in scopes {
            fresh.indexes[scope] = Self.makeIndex(
                context: context, scope: scope, starred: fresh.favorites[scope] ?? []
            )
        }
        return fresh
    }

    // MARK: - Writing

    /// Applies the outcome the service just saved for one item, without re-reading the star table.
    /// `candidateIDs` are every remote ID that matched the row before the write.
    func apply(serverId: UUID, itemType: String, candidateIDs: [String], starredIDs: Set<String>) {
        let write = Write(
            scope: Scope(serverId: serverId, itemType: itemType),
            candidateIDs: candidateIDs,
            starredIDs: starredIDs
        )
        lock.withLock {
            guard snapshot.isLoaded else {
                snapshot.unflushedWrites.append(write)
                return
            }
            snapshot.apply(write)
        }
    }

    /// Replaces whole scopes after a server sync, which can add or drop any row in them.
    func reload(serverId: UUID, itemTypes: [String]) {
        // Before the first load the database already holds these rows, so the load that follows
        // reads them; fetching here as well would only duplicate that work.
        guard lock.withLock({ snapshot.isLoaded }) else { return }
        let context = ModelContext(modelContainer)
        var refreshed: [(scope: Scope, starred: Set<String>, index: Index)] = []
        for itemType in itemTypes {
            let scope = Scope(serverId: serverId, itemType: itemType)
            let sid = scope.serverId
            let type = scope.itemType
            let records = (try? context.fetch(FetchDescriptor<FavoriteRecord>(predicate: #Predicate {
                $0.serverId == sid && $0.itemType == type
            }))) ?? []
            let starred = Set(records.map(\.itemId))
            refreshed.append((scope, starred, Self.makeIndex(context: context, scope: scope, starred: starred)))
        }
        lock.withLock {
            guard snapshot.isLoaded else { return }
            for value in refreshed {
                snapshot.favorites[value.scope] = value.starred
                snapshot.indexes[value.scope] = value.index
            }
            snapshot.unflushedWrites = []
        }
    }

    /// Account cleanup: drop everything, so a later account cannot inherit these stars.
    func reset() {
        lock.withLock {
            // Keep the epoch monotonic: a load already reading the previous account's rows must not
            // look current and install them after this reset.
            let nextEpoch = snapshot.epoch &+ 1
            snapshot = Snapshot()
            snapshot.epoch = nextEpoch
        }
    }

    // MARK: - Index

    /// Builds the alias groups a lookup needs to reach a starred row from any of its remote IDs.
    ///
    /// Only identity groups that contain a starred ID are kept: an identity row for an item nobody
    /// starred can never turn a "no" into a "yes", and a 50,000-item library would otherwise cost
    /// tens of megabytes per scope for nothing. Alias rows are kept whole — they are few, and a
    /// chain can pass through an ID that is not itself starred.
    private static func makeIndex(context: ModelContext, scope: Scope, starred: Set<String>) -> Index {
        let sid = scope.serverId
        let type = scope.itemType
        let aliases = (try? context.fetch(FetchDescriptor<RemoteIDAlias>(predicate: #Predicate {
            $0.serverId == sid && $0.entityTypeRaw == type
        }))) ?? []
        var index = Index()
        for alias in aliases { index.aliases[alias.oldRemoteID] = alias.currentRemoteID }
        guard !starred.isEmpty else { return index }
        let identities = (try? context.fetch(FetchDescriptor<RemoteMediaIdentity>(predicate: #Predicate {
            $0.serverId == sid && $0.entityTypeRaw == type
        }))) ?? []
        for identity in identities {
            let group = [identity.currentRemoteID] + identity.legacyRemoteIDs
            guard group.contains(where: starred.contains) else { continue }
            let groupID = index.groups.count
            index.groups.append(group)
            for key in Set(group) { index.groupIDs[key, default: []].append(groupID) }
        }
        for alias in aliases {
            let terminal = index.resolve(alias.currentRemoteID)
            index.historicalIDs[terminal, default: []] += [alias.oldRemoteID, alias.currentRemoteID]
        }
        return index
    }
}

extension AppContainer {
    /// Star check for a view body, a menu label or a row: a memory lookup on the active server.
    /// Same scope and alias expansion as `FavoritesService.isFavorite`, with no fetch behind it.
    func isFavorite(itemType: FavoriteType, itemId: String) -> Bool {
        guard let serverId = serverState.activeServer?.id else { return false }
        return favoriteStore.isFavorite(serverId: serverId, itemType: itemType.rawValue, itemId: itemId)
    }
}
