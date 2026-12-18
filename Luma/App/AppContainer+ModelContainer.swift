// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import OSLog
import SQLite3
import SwiftData

// MARK: - CloudKit

nonisolated enum LumaCloudKit {
    static let containerIdentifier = "iCloud.com.kyumin.Music.Luma"
}

// MARK: - ModelContainer factory

extension ModelContainer {
    private static let localStoreName = "luma-local"
    private static let localStoreInitializedKey = "luma.localStoreInitialized"
    /// Flip to `true` only after joining the Apple Developer Program and restoring iCloud/CloudKit
    /// entitlements — Personal Teams cannot provision iCloud.
    private static let isCloudKitSyncEnabled = false

    private static func cloudKitDatabase(inMemory: Bool) -> ModelConfiguration.CloudKitDatabase {
        guard isCloudKitSyncEnabled, !inMemory else { return .none }
        return .private(LumaCloudKit.containerIdentifier)
    }

    /// Creates the Luma ModelContainer.
    /// - Parameter inMemory: Pass `true` in tests — Swift Testing parallelises tests,
    ///   so each test must create its own in-memory container (never shared).
    ///
    /// Opening a persistent store is deliberately non-destructive. A transient failure such as
    /// a full disk or temporary file lock must never be interpreted as permission to erase data.
    static func luma(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema([
            ServerConfig.self,
            CachedTrack.self,
            DownloadedTrack.self,
            DownloadedAlbum.self,
            DownloadedPlaylist.self,
            QueueSnapshot.self,
            FavoriteRecord.self,
            PinnedItem.self,
            PlaybackSession.self, // kept for schema-mismatch migration safety; see session() below
            PlaybackEvent.self,   // kept for migration into listening(); see listening() below
            CachedLyrics.self,
            SearchHistoryEntry.self,
            LibraryMetadataSong.self,
            PlaylistCoverChoice.self,
            RemoteIDAlias.self,
            RemoteMediaIdentity.self,
            JellyfinCapabilityRecord.self,
            PlayHistoryEntry.self // durable per-account play history (queue screen)
        ])
        // Keep server identities and offline data in this installation's sandbox.
        let config = ModelConfiguration(localStoreName, schema: schema, isStoredInMemoryOnly: inMemory,
                                        groupContainer: .none, cloudKitDatabase: .none)
        let needsLocalStoreInitialization = !inMemory && !UserDefaults.standard.bool(forKey: localStoreInitializedKey)
        if needsLocalStoreInitialization {
            let legacyGroup = ModelConfiguration(schema: schema, groupContainer: .automatic, cloudKitDatabase: .none)
            let legacyLocal = ModelConfiguration(schema: schema, groupContainer: .none, cloudKitDatabase: .none)
            try migrateLegacyLocalStoreIfNeeded(from: [legacyGroup.url, legacyLocal.url], to: config.url)
        }
        let container = try openStore(named: localStoreName, schema: schema, configuration: config)
        if needsLocalStoreInitialization { UserDefaults.standard.set(true, forKey: localStoreInitializedKey) }
        return container
    }

    static func migrateLegacyLocalStoreIfNeeded(
        from legacyURLs: [URL], to localURL: URL, defaults: UserDefaults = .standard
    ) throws {
        guard !defaults.bool(forKey: localStoreInitializedKey),
              defaults.bool(forKey: "onboardingComplete") || defaults.bool(forKey: "luma.onboarding.pendingWelcome"),
              try !storeExists(at: localURL),
              let source = try legacyURLs.first(where: { try storeExists(at: $0) }) else { return }

        let fileManager = FileManager.default
        let stagingDirectory = localURL.deletingLastPathComponent()
            .appendingPathComponent(".luma-store-migration-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: stagingDirectory) }

        let stagedStore = stagingDirectory.appendingPathComponent(localURL.lastPathComponent)
        try backUpSQLiteStore(from: source, to: stagedStore)
        try fileManager.moveItem(at: stagedStore, to: localURL)
    }

    private nonisolated static func backUpSQLiteStore(from sourceURL: URL, to destinationURL: URL) throws {
        var source: OpaquePointer?
        var destination: OpaquePointer?
        defer {
            sqlite3_close(destination)
            sqlite3_close(source)
        }

        try checkSQLite(sqlite3_open_v2(sourceURL.path, &source, SQLITE_OPEN_READONLY, nil))
        try checkSQLite(sqlite3_open_v2(destinationURL.path, &destination, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil))
        guard let backup = sqlite3_backup_init(destination, "main", source, "main") else {
            throw NSError(domain: "LumaLocalStoreMigration", code: Int(sqlite3_errcode(destination)))
        }

        // A SQLite backup includes committed rows in the source WAL without modifying the shared database.
        let copied = sqlite3_backup_step(backup, -1)
        let finished = sqlite3_backup_finish(backup)
        guard copied == SQLITE_DONE else {
            throw NSError(domain: "LumaLocalStoreMigration", code: Int(copied))
        }
        try checkSQLite(finished)
        // Publish a standalone database file after the backup closes.
        try checkSQLite(sqlite3_exec(destination, "PRAGMA journal_mode = DELETE", nil, nil, nil))
    }

    private nonisolated static func checkSQLite(_ result: Int32) throws {
        guard result == SQLITE_OK else {
            throw NSError(domain: "LumaLocalStoreMigration", code: Int(result))
        }
    }

    private nonisolated static func storeExists(at url: URL) throws -> Bool {
        do {
            return try url.checkResourceIsReachable()
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            return false
        }
    }

    /// Opens a store and preserves it on failure so the app can offer an explicit recovery choice.
    private static func openStore(
        named name: String,
        schema: Schema,
        configuration: ModelConfiguration
    ) throws -> ModelContainer {
        do {
            return try ModelContainer(for: schema, configurations: configuration)
        } catch {
            Logger.boot.error(
                "SwiftData store '\(name, privacy: .public)' failed to open; preserving files: \(error.logSummary, privacy: .public)"
            )
            throw error
        }
    }

    /// Removes the store file plus `-shm` / `-wal` sidecars used by SQLite.
    private static func removeSwiftDataStoreFiles(at url: URL) {
        let fm = FileManager.default
        for candidate in [
            url,
            URL(fileURLWithPath: url.path + "-shm"),
            URL(fileURLWithPath: url.path + "-wal")
        ] {
            guard fm.fileExists(atPath: candidate.path) else { continue }
            do {
                try fm.removeItem(at: candidate)
            } catch {
                Logger.boot.error(
                    "Failed to remove SwiftData file \(candidate.lastPathComponent, privacy: .public): \(error.logSummary, privacy: .public)"
                )
            }
        }
    }

    // MARK: - Stores that used to follow the App Group

    private nonisolated static let listeningStoreName = "luma-listening"
    private nonisolated static let sessionStoreName = "luma-session"
    private nonisolated static let sharedListeningMergedKey = "luma.sharedListeningStoreMerged.v1"
    private nonisolated static let sharedSessionMergedKey = "luma.sharedSessionStoreMerged.v1"

    /// Where SwiftData put a store whose configuration named no container: the App
    /// Group when the installation had that entitlement, the sandbox otherwise.
    /// `nil` when this installation has no App Group, so there is nothing to merge.
    private nonisolated static func sharedStoreURL(named name: String, schema: Schema) -> URL? {
        let shared = ModelConfiguration(name, schema: schema, groupContainer: .automatic, cloudKitDatabase: .none).url
        let local = ModelConfiguration(name, schema: schema, groupContainer: .none, cloudKitDatabase: .none).url
        return shared.standardizedFileURL == local.standardizedFileURL ? nil : shared
    }

    /// Brings Replay history written to the App Group into the sandbox store, once.
    /// The source is only read, so a failure can be retried at the next launch.
    nonisolated static func mergeSharedListeningStore(
        into destination: ModelContainer, from source: URL? = nil, defaults: UserDefaults = .standard
    ) {
        mergeSharedStore(named: listeningStoreName, models: Schema([PlaybackEvent.self]), source: source,
                         doneKey: sharedListeningMergedKey, defaults: defaults) { shared in
            let context = ModelContext(destination)
            let known = Set(try context.fetch(FetchDescriptor<PlaybackEvent>()).map(\.id))
            for event in try ModelContext(shared).fetch(FetchDescriptor<PlaybackEvent>()) where !known.contains(event.id) {
                context.insert(PlaybackEvent(
                    id: event.id, trackId: event.trackId, trackTitle: event.trackTitle,
                    albumId: event.albumId, albumTitle: event.albumTitle, artistId: event.artistId,
                    artistName: event.artistName, genre: event.genre, timestamp: event.timestamp,
                    durationListened: event.durationListened, trackDuration: event.trackDuration,
                    wasCompleted: event.wasCompleted, serverId: event.serverId))
            }
            try context.save()
        }
    }

    /// Brings saved queues written to the App Group into the sandbox store, once.
    /// The newer of two queues for the same account wins.
    nonisolated static func mergeSharedSessionStore(
        into destination: ModelContainer, from source: URL? = nil, defaults: UserDefaults = .standard
    ) {
        mergeSharedStore(named: sessionStoreName, models: Schema([PlaybackSession.self]), source: source,
                         doneKey: sharedSessionMergedKey, defaults: defaults) { shared in
            let context = ModelContext(destination)
            var local = try context.fetch(FetchDescriptor<PlaybackSession>())
            for session in try ModelContext(shared).fetch(FetchDescriptor<PlaybackSession>()) {
                let matches = local.filter { $0.id == session.id }
                if matches.contains(where: { $0.lastUpdated >= session.lastUpdated }) { continue }
                matches.forEach(context.delete)
                local.removeAll { $0.id == session.id }
                let copy = PlaybackSession()
                copy.id = session.id
                copy.currentIndex = session.currentIndex
                copy.currentPosition = session.currentPosition
                copy.queueData = session.queueData
                copy.currentTrackId = session.currentTrackId
                copy.currentTrackTitle = session.currentTrackTitle
                copy.currentTrackArtist = session.currentTrackArtist
                copy.currentTrackCoverArtId = session.currentTrackCoverArtId
                copy.currentTrackDuration = session.currentTrackDuration
                copy.currentTrackIsDownloaded = session.currentTrackIsDownloaded
                copy.lastUpdated = session.lastUpdated
                copy.repeatModeRaw = session.repeatModeRaw
                context.insert(copy)
                local.append(copy)
            }
            try context.save()
        }
    }

    private nonisolated static func mergeSharedStore(
        named name: String, models schema: Schema, source: URL?, doneKey: String, defaults: UserDefaults,
        merge: (ModelContainer) throws -> Void
    ) {
        guard !defaults.bool(forKey: doneKey),
              let source = source ?? sharedStoreURL(named: name, schema: schema) else { return }
        let fileManager = FileManager.default
        let staging = fileManager.temporaryDirectory.appendingPathComponent("luma-merge-\(UUID())", isDirectory: true)
        defer { try? fileManager.removeItem(at: staging) }
        do {
            guard try storeExists(at: source) else {
                defaults.set(true, forKey: doneKey)
                return
            }
            // Work on a copy: opening a store may migrate its file.
            try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
            let copy = staging.appendingPathComponent(source.lastPathComponent)
            try backUpSQLiteStore(from: source, to: copy)
            let configuration = ModelConfiguration(name, schema: schema, url: copy, cloudKitDatabase: .none)
            try merge(try ModelContainer(for: schema, configurations: configuration))
            defaults.set(true, forKey: doneKey)
        } catch {
            Logger.boot.error("Shared store '\(name, privacy: .public)' was not merged: \(error.logSummary, privacy: .public)")
        }
    }

    /// Explicit last-resort wipe of all Luma SwiftData files (main + session + listening).
    /// Call only after the user confirms the destructive recovery action.
    static func resetAllLumaStores() {
        let configs: [ModelConfiguration] = [
            ModelConfiguration(localStoreName, isStoredInMemoryOnly: false, groupContainer: .none, cloudKitDatabase: .none),
            ModelConfiguration(sessionStoreName, isStoredInMemoryOnly: false, groupContainer: .none, cloudKitDatabase: .none),
            ModelConfiguration(listeningStoreName, isStoredInMemoryOnly: false, groupContainer: .none, cloudKitDatabase: .none)
        ]
        for config in configs {
            removeSwiftDataStoreFiles(at: config.url)
        }
        // An explicit reset must not pull in the old shared stores on the next launch.
        UserDefaults.standard.set(true, forKey: localStoreInitializedKey)
        UserDefaults.standard.set(true, forKey: sharedListeningMergedKey)
        UserDefaults.standard.set(true, forKey: sharedSessionMergedKey)
        Logger.boot.warning("Reset all Luma SwiftData store files")
    }

    /// CloudKit-backed store for `PlaybackEvent` (Wrapped / listening history).
    ///
    /// Isolated so downloads and cache stay device-local. `PlaybackEvent` remains in
    /// `luma()` only for one-time migration from older installs.
    static func listening(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema([PlaybackEvent.self])
        do {
            let config = ModelConfiguration(
                "luma-listening",
                schema: schema,
                isStoredInMemoryOnly: inMemory,
                groupContainer: .none,
                cloudKitDatabase: cloudKitDatabase(inMemory: inMemory)
            )
            return try ModelContainer(for: schema, configurations: config)
        } catch {
            // Portal / entitlement misconfig should not brick the app — fall back to local store.
            Logger.boot.error("CloudKit listening store unavailable, using local-only: \(error.logSummary, privacy: .public)")
            let config = ModelConfiguration(
                "luma-listening",
                schema: schema,
                isStoredInMemoryOnly: inMemory,
                groupContainer: .none,
                cloudKitDatabase: .none
            )
            return try openStore(named: "luma-listening", schema: schema, configuration: config)
        }
    }

    /// Isolated container for playback session data (queue + position), synced via CloudKit.
    ///
    /// Separating PlaybackSession from the main container means
    /// PlaybackSessionService.savePosition() (every 5 s during playback) no longer
    /// posts change notifications to the main store coordinator. The main context's
    /// @Query<SearchHistoryEntry> never sees these saves, eliminating the continuous
    /// 5-second render cascade that previously fired during all active playback.
    ///
    /// PlaybackSession.self is retained in luma() purely to avoid a schema-mismatch
    /// migration error when opening existing stores from app versions where it lived
    /// in the main container. That table remains in the main store file but is never
    /// written to after this change.
    /// - Parameter inMemory: Pass `true` in tests.
    static func session(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema([PlaybackSession.self])
        do {
            let config = ModelConfiguration(
                "luma-session",
                schema: schema,
                isStoredInMemoryOnly: inMemory,
                groupContainer: .none,
                cloudKitDatabase: cloudKitDatabase(inMemory: inMemory)
            )
            return try ModelContainer(for: schema, configurations: config)
        } catch {
            Logger.boot.error("CloudKit session store unavailable, using local-only: \(error.logSummary, privacy: .public)")
            let config = ModelConfiguration(
                "luma-session",
                schema: schema,
                isStoredInMemoryOnly: inMemory,
                groupContainer: .none,
                cloudKitDatabase: .none
            )
            return try openStore(named: "luma-session", schema: schema, configuration: config)
        }
    }
}
