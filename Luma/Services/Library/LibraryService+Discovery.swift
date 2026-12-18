// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftData
import SwiftSonic
import OSLog

extension LibraryService {
    func recentlyAddedAlbums(size: Int) async throws -> [AlbumID3] {
        let result = try await albumList(typeKey: "newest", size: size) {
            try await $0.getAlbumList2(type: .newest, size: $1)
        }
        return await presentedAlbums(result)
    }

    func albumsForIndex() async throws -> [AlbumID3] {
        allAlbumsInFlight?.task.cancel()
        allAlbumsInFlight = nil
        allAlbumsCached = nil
        allAlbumsCachedAt = nil
        return try await allAlbums()
    }

    func allAlbums() async throws -> [AlbumID3] {
        let client = try await client()
        let token = try token()
        if let cached = allAlbumsCached, let at = allAlbumsCachedAt,
           Date().timeIntervalSince(at) < Self.allAlbumsTTL { return cached }
        if let existing = allAlbumsInFlight {
            let result = try await existing.task.value
            try await requireCurrent(token)
            return result
        }
        let flight = Flight(task: Task { try await self.fetchAllAlbums(client: client, token: token) })
        allAlbumsInFlight = flight
        defer { if allAlbumsInFlight?.id == flight.id { allAlbumsInFlight = nil } }
        let result = try await flight.task.value
        try await requireCurrent(token)
        allAlbumsCached = result
        albumPresentationCatalog = AtmosVariantCatalogue(albums: result)
        allAlbumsCachedAt = Date()
        return result
    }

    private func fetchAllAlbums(client: SwiftSonicClient, token: Token) async throws -> [AlbumID3] {
        let pageSize = 500
        var all: [AlbumID3] = []
        var seen = Set<String>()
        var cursor = 0
        // At most 200 pages, so a server that never stops paging cannot keep this running.
        for _ in 0..<200 {
            try await requireCurrent(token)
            let page = try await client.getAlbumList2(type: .alphabeticalByName, size: pageSize, offset: cursor)
            try await requireCurrent(token)
            let unseen = page.filter { seen.insert($0.id).inserted }
            if unseen.isEmpty { break }
            all += unseen
            // Servers may cap a page below 500. Stop on no progress, not a short page.
            cursor += page.count
        }
        return all
    }

    func recentlyPlayedAlbums(size: Int) async throws -> [AlbumID3] {
        let result = try await albumList(typeKey: "recent", size: size) {
            try await $0.getAlbumList2(type: .recent, size: $1)
        }
        return await presentedAlbums(result)
    }

    func mostPlayedAlbums(size: Int) async throws -> [AlbumID3] {
        let result = try await albumList(typeKey: "frequent", size: size) {
            try await $0.getAlbumList2(type: .frequent, size: $1)
        }
        return await presentedAlbums(result)
    }

    func randomAlbums(size: Int) async throws -> [AlbumID3] {
        // Random lists are intentionally not long-lived-cached beyond in-flight coalesce.
        let result = try await albumList(typeKey: "random", size: size, cacheTTL: 8) {
            try await $0.getAlbumList2(type: .random, size: $1)
        }
        return await presentedAlbums(result)
    }

    /// Fetch once at the largest requested size; smaller callers share the same response.
    private func albumList(
        typeKey: String,
        size: Int,
        cacheTTL: TimeInterval = albumListTTL,
        fetch: @escaping (SwiftSonicClient, Int) async throws -> [AlbumID3]
    ) async throws -> [AlbumID3] {
        let client = try await client()
        let token = try token()
        let cacheKey = typeKey
        // A stored list answers a request when it holds enough albums, or when the server
        // returned fewer than were asked for (the whole list is already here).
        func covers(_ list: [AlbumID3], requested: Int) -> Bool {
            list.count >= size || list.count < requested
        }
        if let cached = albumListCache[cacheKey], let at = albumListCachedAt[cacheKey],
           Date().timeIntervalSince(at) < cacheTTL,
           covers(cached, requested: albumListRequestedSize[cacheKey] ?? cached.count) {
            return Array(cached.prefix(size))
        }
        if let existing = albumListInFlight[cacheKey], (albumListInFlightSize[cacheKey] ?? 0) >= size {
            let full = try await existing.task.value
            try await requireCurrent(token)
            return Array(full.prefix(size))
        }
        let requestSize = max(size, 60, albumListRequestedSize[cacheKey] ?? 0)
        let flight = Flight(task: Task { try await fetch(client, requestSize) })
        albumListInFlight[cacheKey] = flight
        albumListInFlightSize[cacheKey] = requestSize
        defer { if albumListInFlight[cacheKey]?.id == flight.id { albumListInFlight[cacheKey] = nil } }
        let full = try await flight.task.value
        try await requireCurrent(token)
        albumListCache[cacheKey] = full
        albumListCachedAt[cacheKey] = Date()
        albumListRequestedSize[cacheKey] = requestSize
        return Array(full.prefix(size))
    }

    func randomSongs(size: Int) async throws -> [Song] {
        try await read { try await $0.getRandomSongs(size: size) }
    }

    func songsByGenre(_ genre: String, count: Int) async throws -> [DisplayableSong] {
        let genreSongs = try await read { try await $0.getSongsByGenre(genre, count: count) }
        return Self.asDisplayable(genreSongs)
    }

    func smartShuffleQueue(targetSize: Int) async throws -> [DisplayableSong] {
        guard await isServerOnline() else { return await offlineShuffle(targetSize: targetSize) }
        return try await serverRandomShuffle(targetSize: targetSize)
    }

    private func serverRandomShuffle(targetSize: Int) async throws -> [DisplayableSong] {
        // Product rule: rediscover is TRULY random — no recency weighting,
        // no `played` filtering. The server picks uniformly across the library.
        let picks = try await read { try await $0.getRandomSongs(size: targetSize) }
        Logger.library.debug("Smart shuffle online: \(picks.count) random tracks (target \(targetSize))")
        return Self.asDisplayable(picks)
    }

    /// Extracts distinct artist ids and genres from recent plays, newest first.
    nonisolated static func similaritySeeds(
        from events: [PlaybackEventDTO],
        maxArtists: Int = backfillMaxSeedArtists,
        maxGenres: Int = backfillMaxSeedGenres
    ) -> (artistIds: [String], genres: [String]) {
        var artistPicks: [String] = []
        var genrePicks: [String] = []
        for listen in events {
            if artistPicks.count < maxArtists, let artist = listen.artistId, !artist.isEmpty,
               !artistPicks.contains(artist) {
                artistPicks.append(artist)
            }
            if genrePicks.count < maxGenres, let style = listen.genre, !style.isEmpty,
               !genrePicks.contains(style) {
                genrePicks.append(style)
            }
        }
        return (artistIds: artistPicks, genres: genrePicks)
    }

    /// Shuffles the candidate pool, drops excluded and duplicate ids, and caps at
    /// `targetSize`. Pure — the network-facing caller assembles the inputs.
    nonisolated static func assembleBackfill(
        pool: [DisplayableSong],
        excludedIds: Set<String>,
        targetSize: Int
    ) -> [DisplayableSong] {
        var blocked = excludedIds
        var picked: [DisplayableSong] = []
        for candidate in pool.shuffled() {
            guard blocked.insert(candidate.id).inserted else { continue }
            picked.append(candidate)
            if picked.count == targetSize { break }
        }
        return picked
    }

    func similarBackfillQueue(targetSize: Int, excludedIds: Set<String>) async throws -> [DisplayableSong] {
        guard await isServerOnline() else {
            // Offline: keep the downloads-only fallback, still honoring exclusions.
            let offlinePool = await offlineShuffle(targetSize: targetSize + excludedIds.count)
            return Self.assembleBackfill(pool: offlinePool, excludedIds: excludedIds, targetSize: targetSize)
        }
        let client = try await client()
        let token = try token()

        let history = await listeningStats.recentEvents(limit: 20, serverId: token.identity.serverID.uuidString)
        try await requireCurrent(token)
        // Never re-serve what the user just heard.
        var excluded = excludedIds.union(history.map { $0.trackId })

        var candidates: [DisplayableSong] = []

        // Prefer OpenSubsonic sonicSimilarity (Navidrome 0.62+ / AudioMuse-AI) when available.
        if let seedId = history.first?.trackId,
           let sonic = await fetchSonicSimilarTracks(seedId: seedId, count: targetSize + 10, client: client, token: token) {
            candidates += sonic
        }
        try await requireCurrent(token)

        // No ≥30s listening history yet → degrade to pure random (after sonic attempt).
        let seeds = Self.similaritySeeds(from: history)
        if !history.isEmpty {
            // Cheap genre pulls first (one request each) — prefer these over album walks.
            for style in seeds.genres {
                let genreSongs = try? await client.getSongsByGenre(style, count: Self.backfillGenreFetchCount)
                candidates += Self.asDisplayable(genreSongs ?? [])
                try await requireCurrent(token)
            }
            // Artist candidates: sample a few newest albums only — never full discographies
            // mid-playback (that stampeded getAlbum and starved the audio stream).
            for seedArtist in seeds.artistIds {
                let sampled = await fetchSampleTracksForBackfill(forArtistID: seedArtist, client: client, token: token)
                try await requireCurrent(token)
                candidates += sampled
            }
        }

        var queue = Self.assembleBackfill(pool: candidates, excludedIds: excluded, targetSize: targetSize)

        // Thin pool (small library, empty genres) or no history: top up with random.
        if queue.count < targetSize {
            let randomPicks = (try? await client.getRandomSongs(size: targetSize + excluded.count)) ?? []
            try await requireCurrent(token)
            excluded.formUnion(queue.map(\.id))
            let missing = targetSize - queue.count
            let topUp = Self.assembleBackfill(pool: Self.asDisplayable(randomPicks), excludedIds: excluded, targetSize: missing)
            queue += topUp
        }

        Logger.library.debug("Similar backfill: \(queue.count)/\(targetSize) tracks (seeds: \(seeds.artistIds.count) artists, \(seeds.genres.count) genres, recent: \(history.count))")
        return queue
    }

    /// Audio-similarity matches when the server advertises `sonicSimilarity`.
    private func fetchSonicSimilarTracks(
        seedId: String, count: Int, client: SwiftSonicClient, token: Token
    ) async -> [DisplayableSong]? {
        if let retryAfter = sonicSimilarityRetryAfter, ContinuousClock.now < retryAfter { return nil }
        do {
            let caps = try await client.loadCapabilities()
            guard caps.supports(.sonicSimilarity) else { return nil }
            if Task.isCancelled { throw CancellationError() }
            let matches = try await client.getSonicSimilarTracks(id: seedId, count: count)
            let songs = matches
                .filter { $0.similarity >= 0 }
                .map { DisplayableSong(from: $0.entry) }
            guard !songs.isEmpty else { return nil }
            Logger.library.debug("Sonic similarity: \(songs.count) matches for seed=\(seedId, privacy: .public)")
            return songs
        } catch {
            guard (try? await requireCurrent(token)) != nil, token.generation == cacheGeneration,
                  !UserFacingError.isCancellation(error) else { return nil }
            if Self.sonicServiceUnavailable(error) {
                sonicSimilarityRetryAfter = ContinuousClock.now + .seconds(120)
                Logger.library.debug("Sonic similarity service unavailable. Backfill is using the library for two minutes.")
            } else {
                Logger.library.debug("Sonic similarity unavailable: \(error.logSummary, privacy: .public)")
            }
            return nil
        }
    }

    nonisolated static func sonicServiceUnavailable(_ error: any Error) -> Bool {
        guard let sonicError = error as? SwiftSonicError else { return false }
        switch sonicError {
        case .api(let failure):
            return failure.code == .generic && failure.message.localizedCaseInsensitiveContains("connection refused")
        case .httpError(let status, _, _):
            return (500...599).contains(status)
        default:
            return false
        }
    }

    /// Lightweight artist sample for auto-extend — at most `backfillMaxAlbumsPerArtist`
    /// newest albums, low concurrency, no download-status checks.
    private func fetchSampleTracksForBackfill(forArtistID artistID: String, client: SwiftSonicClient, token: Token) async -> [DisplayableSong] {
        let artistDetail: ArtistID3
        if let cached = artistDetailCache.value(forKey: artistID) { artistDetail = cached }
        else {
            guard let fetched = try? await client.getArtist(id: artistID),
                  (try? await requireCurrent(token)) != nil else { return [] }
            artistDetail = fetched
            artistDetailCache.insert(fetched, forKey: artistID, cost: 1 + (fetched.album?.count ?? 0))
        }
        let albums = (artistDetail.album ?? []).sorted(by: Self.newestFirst)
        let sample = Array(albums.prefix(Self.backfillMaxAlbumsPerArtist))
        guard !sample.isEmpty else { return [] }

        var collected: [DisplayableSong] = []
        await withTaskGroup(of: [DisplayableSong].self) { group in
            var started = 0
            let limit = Self.backfillAlbumConcurrency

            while started < min(limit, sample.count) {
                let albumId = sample[started].id
                group.addTask { await self.fetchAlbumTracksLightweight(albumId: albumId, client: client, token: token) }
                started += 1
            }

            while let songs = await group.next() {
                collected += songs
                guard started < sample.count else { continue }
                let albumId = sample[started].id
                group.addTask { await self.fetchAlbumTracksLightweight(albumId: albumId, client: client, token: token) }
                started += 1
            }
        }

        Logger.library.debug(
            "[ARTIST-TRACKS] backfill sample \(min(sample.count, Self.backfillMaxAlbumsPerArtist))/\(albums.count) albums artistId=\(artistID, privacy: .public) tracks=\(collected.count)"
        )
        return collected
    }

    private func fetchAlbumTracksLightweight(albumId: String, client: SwiftSonicClient, token: Token) async -> [DisplayableSong] {
        do {
            try await requireCurrent(token)
            let detail: AlbumID3
            if let cached = albumDetailCache.value(forKey: albumId) { detail = cached }
            else { detail = try await client.getAlbum(id: albumId) }
            try await requireCurrent(token)
            albumDetailCache.insert(detail, forKey: albumId, cost: 1 + (detail.song?.count ?? 0))
            return (detail.song ?? []).map { DisplayableSong(from: $0, isDownloaded: false) }
        } catch {
            Logger.library.error("[ARTIST-TRACKS] backfill album \(albumId) failed: \(error.logSummary, privacy: .public)")
            return []
        }
    }

    private func offlineShuffle(targetSize: Int) async -> [DisplayableSong] {
        guard let serverID = await activeServerID() else {
            Logger.library.debug("Smart shuffle offline: no active server, returning empty")
            return []
        }

        // Local listening history (on device only) decides which downloaded tracks come
        // first. Bounded like the Listen Again shelf: this is a shuffle, not an export.
        // `recentEvents` applies the Replay/account server id mapping for us.
        let recent = await listeningStats.recentEvents(limit: 1_200, serverId: serverID.uuidString)
        var history: [String: TrackListenHistory] = [:]
        for listen in recent where !listen.trackId.isEmpty {
            let share = ListeningProfile.completion(durationListened: listen.durationListened,
                                                    trackDuration: listen.trackDuration,
                                                    wasCompleted: listen.wasCompleted)
            let skipped = ListeningProfile.isSkip(completion: share, wasCompleted: listen.wasCompleted)
            history[listen.trackId, default: TrackListenHistory()]
                .record(completion: share, skipped: skipped, seconds: listen.durationListened, at: listen.timestamp)
        }

        // A let snapshot keeps the closure @Sendable under strict concurrency.
        let historySnapshot = history
        let shuffled: [DisplayableSong] = await MainActor.run {
            let context = ModelContext(modelContainer)
            let request = FetchDescriptor<DownloadedTrack>(predicate: #Predicate<DownloadedTrack> { $0.serverId == serverID })
            let available = (try? context.fetch(request)) ?? []
            if available.isEmpty {
                Logger.library.debug("Smart shuffle offline: no downloads available")
                return []
            }
            // Without history the previous uniform shuffle is kept exactly.
            let chosen: [DownloadedTrack]
            if historySnapshot.isEmpty {
                chosen = Array(available.shuffled().prefix(targetSize))
            } else {
                let now = Date()
                let ordered = ListeningProfile.weightedOrder(available) { track in
                    let listened = historySnapshot[track.songId]
                        ?? track.currentRemoteID.flatMap { historySnapshot[$0] }
                        ?? track.legacyRemoteIDs?.lazy.compactMap { historySnapshot[$0] }.first
                    return ListeningProfile.weight(listened, now: now)
                }
                chosen = Array(ordered.prefix(targetSize))
            }
            Logger.library.debug("Smart shuffle offline: \(chosen.count) tracks from \(available.count) downloads, \(historySnapshot.count) with history")
            return chosen.map { DisplayableSong(from: $0) }
        }

        return shuffled
    }
}
