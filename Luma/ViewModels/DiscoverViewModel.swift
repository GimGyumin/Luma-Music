// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic
import OSLog

/// Memory + disk cache so Home paints instantly on cold start.
@MainActor
enum DiscoverSectionsCache {
    private(set) static var recentlyPlayed: [AlbumID3] = []
    private(set) static var mostPlayed: [AlbumID3] = []
    private(set) static var suggestedSelection: [AlbumID3] = []
    private static var loadedAt: Date?
    private static var diskServerId: String?
    private static var didLoadFromDisk = false
    /// Serializes atomic writes/deletes. Detached fire-and-forget mutations could previously
    /// finish out of order, letting an older Home payload overwrite a newer one (or reappear
    /// immediately after the user cleared the cache).
    private static var diskMutationTask: Task<Void, Never>?
    /// Soft TTL for skipping a network refresh; stale disk data still paints the UI.
    private static let ttl: TimeInterval = 90

    nonisolated private struct DiskPayload: Codable, Sendable {
        let serverId: String
        let loadedAt: Date
        let recentlyPlayed: [AlbumID3]
        let mostPlayed: [AlbumID3]
        let suggestedSelection: [AlbumID3]
    }

    static var isFresh: Bool {
        guard let loadedAt else { return false }
        return Date().timeIntervalSince(loadedAt) < ttl
            && hasContent
    }

    static var hasContent: Bool {
        !recentlyPlayed.isEmpty || !mostPlayed.isEmpty || !suggestedSelection.isEmpty
    }

    /// Loads last successful Home shelves from disk (server-scoped). Safe to call repeatedly.
    static func hydrateFromDiskIfNeeded(serverId: String?) async {
        if didLoadFromDisk {
            if let serverId, let diskServerId, serverId != diskServerId {
                clearMemory()
                await loadFromDisk(matching: serverId)
            }
            return
        }
        didLoadFromDisk = true
        await loadFromDisk(matching: serverId)
    }

    static func store(recent: [AlbumID3], frequent: [AlbumID3], suggested: [AlbumID3], serverId: String?) {
        recentlyPlayed = recent
        mostPlayed = frequent
        suggestedSelection = suggested
        loadedAt = Date()
        let sid = serverId ?? diskServerId
        if let sid {
            diskServerId = sid
            let payload = DiskPayload(
                serverId: sid,
                loadedAt: loadedAt ?? Date(),
                recentlyPlayed: recentlyPlayed,
                mostPlayed: mostPlayed,
                suggestedSelection: suggestedSelection
            )
            let previousMutation = diskMutationTask
            diskMutationTask = Task.detached(priority: .utility) {
                if let previousMutation { await previousMutation.value }
                Self.writePayload(payload)
            }
        }
    }

    static func clear() {
        clearMemory()
        didLoadFromDisk = false
        diskServerId = nil
        let previousMutation = diskMutationTask
        diskMutationTask = Task.detached(priority: .utility) {
            if let previousMutation { await previousMutation.value }
            Self.deleteCacheFile()
        }
    }

    private static func clearMemory() {
        recentlyPlayed = []
        mostPlayed = []
        suggestedSelection = []
        loadedAt = nil
    }

    private static func loadFromDisk(matching serverId: String?) async {
        // Never hydrate a file while a preceding write/delete is still in progress.
        if let diskMutationTask { await diskMutationTask.value }
        let payload: DiskPayload? = await Task.detached(priority: .utility) {
            Self.readPayload()
        }.value
        guard let payload else { return }
        if let serverId, payload.serverId != serverId { return }
        recentlyPlayed = payload.recentlyPlayed
        mostPlayed = payload.mostPlayed
        suggestedSelection = payload.suggestedSelection
        loadedAt = payload.loadedAt
        diskServerId = payload.serverId
    }

    /// Decodes the saved shelves; a missing or unreadable file simply yields `nil`.
    nonisolated private static func readPayload() -> DiskPayload? {
        guard let url = fileURL(), let raw = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(DiskPayload.self, from: raw)
    }

    /// Best-effort atomic write; encoding or I/O failures leave the previous file untouched.
    nonisolated private static func writePayload(_ payload: DiskPayload) {
        guard let url = fileURL(), let encoded = try? JSONEncoder().encode(payload) else { return }
        try? encoded.write(to: url, options: .atomic)
    }

    nonisolated private static func deleteCacheFile() {
        if let url = fileURL() { try? FileManager.default.removeItem(at: url) }
    }

    /// `Application Support/app.luma/discover-sections-cache.json`, creating the folder on demand.
    nonisolated private static func fileURL() -> URL? {
        let fileManager = FileManager.default
        do {
            let supportRoot = try fileManager.url(
                for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
            )
            let folder = supportRoot.appendingPathComponent("app.luma", isDirectory: true)
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder.appendingPathComponent("discover-sections-cache.json")
        } catch {
            return nil
        }
    }
}

@Observable
@MainActor
final class DiscoverViewModel {
    private let libraryService: any LibraryServiceProtocol
    private let recommender: RecommendationService
    private let personalMixService: PersonalMixService?

    // MARK: - State

    private(set) var recentlyPlayed = [AlbumID3]()
    private(set) var mostPlayed = [AlbumID3]()
    private(set) var suggestedSelection: [AlbumID3] = []
    private(set) var personalMixes: [PersonalMix] = []
    private(set) var personalMixesLoaded = false
    private(set) var isLoading = false
    private(set) var loadError: (any Error)?
    private(set) var freshReleases = [AlbumRecommendation]()
    private(set) var isLoadingFreshReleases = false
    private(set) var spatialAlbums: [AlbumID3] = []
    private(set) var isLoadingSpatialAlbums: Bool = false
    private(set) var replaySummary: WrappedData?
    private(set) var isLoadingReplaySummary = false
    private var deferredPersonalMixTask: Task<Void, Never>?
    private var deferredMixGeneration = 0

    init(
        libraryService: any LibraryServiceProtocol,
        recommendationService recommender: RecommendationService,
        personalMixService: PersonalMixService? = nil,
        serverId: String? = nil
    ) {
        self.libraryService = libraryService
        self.recommender = recommender
        self.personalMixService = personalMixService
        self.personalMixesLoaded = personalMixService == nil
        // Reading the disk cache is async, so it runs on the next turn and init stays synchronous.
        Task { @MainActor in await self.restoreCachedShelves(serverId: serverId) }
    }

    nonisolated private static let log = Logger.discover

    /// Shows the saved shelves (if any) once the disk cache has been read.
    private func restoreCachedShelves(serverId: String?) async {
        await DiscoverSectionsCache.hydrateFromDiskIfNeeded(serverId: serverId)
        guard DiscoverSectionsCache.hasContent else { return }
        applyCache()
    }

    isolated deinit {
        deferredPersonalMixTask?.cancel()
    }

    // MARK: - Derived state

    /// True when the initial fetch is in progress and we have nothing to show yet.
    var isInitialLoading: Bool {
        isLoading && recentlyPlayed.isEmpty && mostPlayed.isEmpty && suggestedSelection.isEmpty
    }

    /// True when load failed and we have nothing to show.
    var isErrorState: Bool {
        loadError != nil && recentlyPlayed.isEmpty && mostPlayed.isEmpty && suggestedSelection.isEmpty
    }

    // MARK: - Loading

    /// Lightweight Home dashboard — paint from cache immediately, then refresh.
    func loadHomeDashboard(forceRefresh: Bool = false, serverId: String? = nil) async {
        await DiscoverSectionsCache.hydrateFromDiskIfNeeded(serverId: serverId)

        if !forceRefresh, DiscoverSectionsCache.hasContent {
            applyCache()
            AppBootGate.markHomeReady()
            if DiscoverSectionsCache.isFresh {
                // Shelves are fresh — don't storm getTopSongs alongside Home cover decode.
                scheduleDeferredPersonalMixes(serverId: serverId, forceRefresh: forceRefresh)
                return
            }
            // Stale disk/memory content is already on screen — soft-refresh below.
        } else if !forceRefresh, !recentlyPlayed.isEmpty {
            fillMissingShelvesFromCache()
            AppBootGate.markHomeReady()
            scheduleDeferredPersonalMixes(serverId: serverId, forceRefresh: forceRefresh)
            return
        }

        let hadContent = !recentlyPlayed.isEmpty || !mostPlayed.isEmpty || !suggestedSelection.isEmpty
        if !hadContent {
            isLoading = true
        }

        do {
            // One request first so UI can paint; unlock other tabs before the remaining shelves.
            let recent = try await libraryService.recentlyPlayedAlbums(size: 16)
            recentlyPlayed = recent
            loadError = nil
            isLoading = false
            AppBootGate.markHomeReady()

            async let frequentTask: [AlbumID3] = {
                do {
                    return try await libraryService.mostPlayedAlbums(size: 16)
                } catch {
                    if UserFacingError.isCancellation(error) { return [] }
                    Logger.discover.error("Failed to load Frequently Played: \(error.logSummary, privacy: .public)")
                    return []
                }
            }()
            async let suggestedTask: [AlbumID3] = {
                do {
                    return try await libraryService.randomAlbums(size: 16)
                } catch {
                    if UserFacingError.isCancellation(error) { return [] }
                    Logger.discover.error("Failed to load Suggested Selection: \(error.logSummary, privacy: .public)")
                    return []
                }
            }()
            let frequent = await frequentTask
            let suggested = await suggestedTask
            // Assign remaining shelves together (one NavigationLink registration wave).
            mostPlayed = frequent
            suggestedSelection = suggested
            DiscoverSectionsCache.store(
                recent: recent,
                frequent: frequent,
                suggested: suggested,
                serverId: serverId
            )
            // Mixes are the heaviest network burst — defer them off the cold-start critical path.
            scheduleDeferredPersonalMixes(serverId: serverId, forceRefresh: forceRefresh)
        } catch is CancellationError {
            isLoading = false
            AppBootGate.markHomeReady()
        } catch {
            if UserFacingError.isCancellation(error) {
                isLoading = false
                AppBootGate.markHomeReady()
                return
            }
            if !hadContent {
                loadError = error
            }
            isLoading = false
            AppBootGate.markHomeReady()
            Logger.discover.error("Failed to load Home dashboard: \(error.logSummary, privacy: .public)")
        }
    }

    /// This month's listening, for the Replay card. Dropped when the account changes meanwhile.
    func loadReplaySummary(from stats: StatsService, serverState: ServerState) async {
        guard let server = serverState.activeServer else {
            replaySummary = nil
            return
        }
        isLoadingReplaySummary = true
        defer { isLoadingReplaySummary = false }
        let summary = await stats.wrappedData(for: .currentMonth(), serverId: server.id.uuidString, calendar: .current)
        guard !Task.isCancelled, serverState.activeServer?.localReplayID == server.localReplayID else { return }
        replaySummary = summary
    }

    /// Newest first; releases without a date sink to the end.
    func loadFreshReleases() async {
        isLoadingFreshReleases = true
        let releases: [AlbumRecommendation]
        do {
            releases = try await recommender.freshReleases(limit: 10, daysWindow: 7)
        } catch {
            Self.log.error("Failed to load fresh releases: \(error.logSummary, privacy: .public)")
            isLoadingFreshReleases = false
            return
        }
        freshReleases = releases.sorted { lhs, rhs in
            (lhs.releaseDate ?? .distantPast) > (rhs.releaseDate ?? .distantPast)
        }
        isLoadingFreshReleases = false
    }

    /// Pages through metadata so rare multichannel albums are not lost in a random sample.
    func loadSpatialAlbums(force: Bool = false) async {
        guard !isLoadingSpatialAlbums else { return }
        if !force, !spatialAlbums.isEmpty { return }
        isLoadingSpatialAlbums = true
        defer { isLoadingSpatialAlbums = false }
        let wanted = 24
        do {
            var knownAlbumIDs = Set<String>()
            var collected = [AlbumID3]()
            var nextOffset = 0
            var visitedPageHeads = Set<String>()
            while collected.count < wanted {
                if Task.isCancelled { throw CancellationError() }
                let page = try await libraryService.librarySongs(offset: nextOffset, count: 500)
                let usesRandomFallback = page.isEmpty && nextOffset == 0
                let batch = usesRandomFallback ? try await libraryService.randomSongs(size: 500) : page
                // An empty batch, or one that starts where an earlier one did, means the server stopped paging.
                guard let head = batch.first, visitedPageHeads.insert(head.id).inserted else { break }
                nextOffset += batch.count
                for track in batch where AudioQualityClassifier.isSpatialOrMultichannel(DisplayableSong(from: track)) {
                    guard let albumID = track.albumId, !albumID.isEmpty,
                          knownAlbumIDs.insert(albumID).inserted else { continue }
                    collected.append(Self.spatialAlbumStub(from: track, albumID: albumID))
                    if collected.count >= wanted { break }
                }
                spatialAlbums = collected
                if usesRandomFallback { break }
            }
            spatialAlbums = collected
        } catch {
            if UserFacingError.isCancellation(error) { return }
            Logger.discover.error("Failed to load Spatial Audio albums: \(error.logSummary, privacy: .public)")
        }
    }

    /// A one-song album placeholder built from a track's album fields.
    private static func spatialAlbumStub(from track: Song, albumID: String) -> AlbumID3 {
        AlbumID3(
            id: albumID,
            name: track.album ?? track.title,
            songCount: 1,
            duration: track.duration ?? 0,
            artist: track.artist,
            artistId: track.artistId,
            coverArt: track.coverArt,
            year: track.year,
            genre: track.genre
        )
    }

    private static let deferredMixDelay = Duration.milliseconds(500)

    private func scheduleDeferredPersonalMixes(serverId: String?, forceRefresh: Bool = false) {
        if forceRefresh { deferredPersonalMixTask?.cancel(); deferredPersonalMixTask = nil }
        guard deferredPersonalMixTask == nil else { return }
        deferredMixGeneration += 1
        let generation = deferredMixGeneration
        deferredPersonalMixTask = Task(priority: .utility) { @MainActor [weak self] in
            defer {
                if self?.deferredMixGeneration == generation { self?.deferredPersonalMixTask = nil }
            }
            // One short yield lets the Home shelves paint before the sequential mix
            // builders touch the network. The first completed mix is published
            // progressively, so this no longer waits for the full six-kind build.
            try? await Task.sleep(for: Self.deferredMixDelay)
            guard !Task.isCancelled else { return }
            await self?.loadPersonalMixes(serverId: serverId, forceRefresh: forceRefresh, progressive: true)
        }
    }

    private func loadPersonalMixes(serverId: String?, forceRefresh: Bool, progressive: Bool = false) async {
        guard let personalMixService else {
            personalMixesLoaded = true
            return
        }
        if progressive {
            let mixes = await personalMixService.mixes(
                serverId: serverId,
                forceRefresh: forceRefresh,
                priorityKinds: [.heavyRotation, .essentials, .newMusic, .getUp, .chill, .focus]
            ) { [weak self] partial in
                // Paint each completed mix without waiting for the remaining builders.
                self?.personalMixes = partial
            }
            guard !Task.isCancelled else { return }
            personalMixes = mixes
            personalMixesLoaded = true
            publishMixesToWidget(mixes)
            return
        }
        if !forceRefresh, !personalMixes.isEmpty {
            personalMixesLoaded = true
            return
        }
        let mixes = await personalMixService.mixes(serverId: serverId, forceRefresh: forceRefresh)
        guard !Task.isCancelled else { return }
        personalMixes = mixes
        personalMixesLoaded = true
        publishMixesToWidget(mixes)
    }

    /// One small App Group snapshot for the recommendations widget. Writing it here
    /// reuses the already-built personal mixes and never starts a second recommendation
    /// graph; an unchanged snapshot does not reload WidgetKit.
    private func publishMixesToWidget(_ mixes: [PersonalMix]) {
        PersonalMixWidgetSnapshot.publish(mixes)
    }

    private func applyCache() {
        recentlyPlayed = DiscoverSectionsCache.recentlyPlayed
        mostPlayed = DiscoverSectionsCache.mostPlayed
        suggestedSelection = DiscoverSectionsCache.suggestedSelection
    }

    private func fillMissingShelvesFromCache() {
        guard DiscoverSectionsCache.hasContent else { return }
        if mostPlayed.isEmpty {
            mostPlayed = DiscoverSectionsCache.mostPlayed
        }
        if suggestedSelection.isEmpty {
            suggestedSelection = DiscoverSectionsCache.suggestedSelection
        }
    }
}
