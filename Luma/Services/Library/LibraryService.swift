// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftData
import SwiftSonic
import OSLog

actor LibraryService: LibraryServiceProtocol {
    private let serverService: any ServerServiceProtocol
    let modelContainer: ModelContainer
    private let downloadService: any DownloadServiceProtocol
    private let replay: ReplayHistorySync?
    let listeningStats: StatsService
    private let libraryIndex: LibraryIndexService?
    private var sessionClient: SwiftSonicClient?
    private var cachedIdentity: ServerRequestIdentity?
    var cacheGeneration: UInt64 = 0
    nonisolated struct Token: Sendable {
        let identity: ServerRequestIdentity
        let generation: UInt64
    }
    nonisolated struct Flight<Value: Sendable>: Sendable {
        let id: UUID = .init()
        let task: Task<Value, Error>
    }
    /// Normalized artist name → artist, built lazily for `findArtist(byName:)`.
    var artistsByName: [String: ArtistID3]?
    var artistIndexTask: Task<Void, Never>?
    nonisolated struct CachedArtistInfo { let info: ArtistInfo; let requestedCount: Int }
    var artistInfoCache = ExpiringBoundedCache<String, CachedArtistInfo>(countLimit: 128, costLimit: 8_000, lifetime: 300)
    /// Short-lived detail caches — cut repeat getArtist/getAlbum when album↔artist navigation stacks.
    var artistDetailCache = ExpiringBoundedCache<String, ArtistID3>(countLimit: 64, costLimit: 8_000, lifetime: 300)
    var albumDetailCache = ExpiringBoundedCache<String, AlbumID3>(countLimit: 128, costLimit: 20_000, lifetime: 300)
    private var artistInFlight: [String: Flight<ArtistID3>] = [:]
    private var albumInFlight: [String: Flight<AlbumID3>] = [:]
    /// Similar-artist counts satisfied by each cached ArtistInfo (so count:0 can't block count:20).
    /// Coalesce concurrent getAlbumList2 / getStarred2 (Home + Library + Discover stampede).
    var albumListCache: [String: [AlbumID3]] = [:]
    var albumListInFlight: [String: Flight<[AlbumID3]>] = [:]
    private var starred2InFlight: (id: UUID, task: Task<Starred2, Error>)?
    private var starred2Generation: UInt64 = 0
    private var starred2Cached: Starred2?
    private var starred2CachedAt: Date?
    nonisolated private static let starred2TTL: TimeInterval = 30
    nonisolated static let albumListTTL: TimeInterval = 45
    nonisolated static let allAlbumsTTL: TimeInterval = 60
    var albumListCachedAt: [String: Date] = [:]
    /// The size each cached list / in-flight request asked the server for. A list stored for a
    /// smaller request must not answer a larger one with a shortened result. One entry per list
    /// type, so these stay a handful of entries.
    var albumListRequestedSize: [String: Int] = [:]
    var albumListInFlightSize: [String: Int] = [:]
    /// Full-library `allAlbums()` coalescing — cover-preload reconcile, the Albums list, the
    /// library index and Add Music all fetch the whole catalog at launch. Without this each
    /// one independently re-pages the library and storms `getAlbumList2`.
    var allAlbumsCached: [AlbumID3]?
    var allAlbumsCachedAt: Date?
    var allAlbumsInFlight: Flight<[AlbumID3]>?
    var albumPresentationCatalog: AtmosVariantCatalogue?
    private struct CopyrightResult { let text: String? }
    private var copyrightCache = ExpiringBoundedCache<String, CopyrightResult>(countLimit: 128, costLimit: 128, lifetime: 3600)
    private var copyrightFlights: [String: Flight<CopyrightResult?>] = [:]
    private var copyrightInspectionCooldown: (identity: ServerRequestIdentity, expires: ContinuousClock.Instant)?
    var sonicSimilarityRetryAfter: ContinuousClock.Instant?

    init(
        serverService: any ServerServiceProtocol,
        modelContainer: ModelContainer,
        downloadService: any DownloadServiceProtocol,
        statsService: StatsService,
        replay: ReplayHistorySync? = nil,
        libraryIndex: LibraryIndexService? = nil
    ) {
        self.serverService = serverService
        self.modelContainer = modelContainer
        self.downloadService = downloadService
        self.replay = replay
        listeningStats = statsService
        self.libraryIndex = libraryIndex
    }

    func presentedAlbums(_ albums: [AlbumID3]) async -> [AlbumID3] {
        if let cachedIdentity,
           !(await MainActor.run { serverService.state.requestIsCurrent(cachedIdentity) }) { return [] }
        if let albumPresentationCatalog { return albumPresentationCatalog.presented(albums) }
        guard let libraryIndex else { return AtmosAlbumPolicy.presented(albums) }
        return await libraryIndex.presentedAlbums(albums)
    }

    func displayAlbum(id: String) async throws -> AlbumID3 {
        let requested = try await album(id: id)
        let token = try token()
        // getArtist is bounded to this artist and provides a cold-start pairing without
        // waiting for an entire library scan. Missing artist metadata stays unmerged.
        let siblings: [AlbumID3]
        if let artistID = requested.artistId {
            siblings = (try? await artist(id: artistID).album) ?? [requested]
        } else if let libraryIndex {
            siblings = await libraryIndex.variantAlbums(for: requested)
        } else { siblings = [requested] }
        try await requireCurrent(token)
        let catalog = siblings.contains(where: { $0.id == requested.id }) ? siblings : siblings + [requested]
        let pairs = AtmosAlbumPolicy.pairs(in: catalog)
        let baseID = pairs[requested.id] ?? requested.id
        let base = baseID == requested.id ? requested : try await album(id: baseID)
        try await requireCurrent(token)
        let originalEntries = base.song ?? []
        var entries = originalEntries
        var entryIDs = Set(originalEntries.map(\.id))
        let originals = originalEntries.map { DisplayableSong(from: $0) }
        var versions = [base]
        for variant in catalog where variant.id != baseID {
            let isPairedAlbum = pairs[variant.id] == baseID
            // A same-artist Atmos collection can supply audio without becoming
            // part of this album's displayed metadata or track list.
            let isAudioCollection = libraryIndex != nil && AtmosAlbumPolicy.isAtmos(variant.name)
                && AtmosAlbumPolicy.hasSameArtist(base, variant)
            guard isPairedAlbum || isAudioCollection else { continue }
            let detail = try? await album(id: variant.id)
            try await requireCurrent(token)
            if let detail { versions.append(detail) }
            guard isPairedAlbum else { continue }
            for song in detail?.song ?? [] {
                guard !entryIDs.contains(song.id) else { continue }
                let candidate = DisplayableSong(from: song)
                // Retain every original occurrence; only append variant-exclusive songs.
                guard !originals.contains(where: { AtmosVariantCatalogue.compatible($0, candidate) }) else { continue }
                entries.append(song)
                entryIDs.insert(song.id)
            }
        }
        if let libraryIndex {
            await libraryIndex.registerAlbumVersions(versions, serverId: token.identity.serverID)
            try await requireCurrent(token)
        }
        // A server may store stereo and Atmos files under the very same album ID.
        // Keep the stereo row and retain both physical files in the playback catalogue.
        let displayedIDs = Set(AtmosVariantCatalogue.presentedSongs(entries.map { DisplayableSong(from: $0) }).map(\.id))
        entries.removeAll { !displayedIDs.contains($0.id) }
        if entries.elementsEqual(originalEntries, by: { $0.id == $1.id }) { return base }
        return AtmosAlbumPolicy.combining(base, songs: entries)
    }

    func client() async throws -> SwiftSonicClient {
        let identity = try await MainActor.run {
            guard let sid = serverService.state.activeServer?.id else { throw LumaError.serverNotConfigured }
            return try serverService.state.requestIdentity(for: sid)
        }
        if let sessionClient, cachedIdentity == identity { return sessionClient }
        if cachedIdentity != identity {
            clearClientCache()
            cachedIdentity = identity
        }
        let generation = cacheGeneration
        let built = try await serverService.makeSwiftSonicClient()
        try await requireCurrent(Token(identity: identity, generation: generation))
        sessionClient = built
        return built
    }

    func token() throws -> Token {
        guard let cachedIdentity else { throw CancellationError() }
        return Token(identity: cachedIdentity, generation: cacheGeneration)
    }

    func requireCurrent(_ token: Token) async throws {
        if Task.isCancelled { throw CancellationError() }
        guard await MainActor.run(body: { serverService.state.requestIsCurrent(token.identity) }),
              token.generation == cacheGeneration, token.identity == cachedIdentity else { throw CancellationError() }
    }

    func read<T: Sendable>(_ body: (SwiftSonicClient) async throws -> T) async throws -> T {
        let client = try await client()
        let token = try token()
        let result = try await body(client)
        try await requireCurrent(token)
        return result
    }

    func invalidateClientCache() async { clearClientCache() }

    func trimDetailCaches() {
        artistInfoCache.removeAll()
        artistDetailCache.removeAll()
        albumDetailCache.removeAll()
        copyrightCache.removeAll()
        // Whole-catalog responses expire only when read, so after a memory warning
        // they otherwise stay resident until the account changes.
        allAlbumsCached = nil
        allAlbumsCachedAt = nil
        albumListCache.removeAll()
        albumListCachedAt.removeAll()
        albumListRequestedSize.removeAll()
        starred2Cached = nil
        starred2CachedAt = nil
    }

    private func clearClientCache() {
        cacheGeneration &+= 1
        cachedIdentity = nil

        sessionClient = nil
        trimDetailCaches()
        for flight in artistInFlight.values { flight.task.cancel() }
        for flight in albumInFlight.values { flight.task.cancel() }
        for flight in copyrightFlights.values { flight.task.cancel() }
        copyrightFlights = [:]
        copyrightInspectionCooldown = nil
        sonicSimilarityRetryAfter = nil
        for flight in albumListInFlight.values { flight.task.cancel() }
        starred2InFlight?.task.cancel()
        artistInFlight = [:]
        albumInFlight = [:]
        albumListCache = [:]
        albumListCachedAt = [:]
        albumListInFlight = [:]
        albumListRequestedSize = [:]
        albumListInFlightSize = [:]
        allAlbumsCached = nil
        albumPresentationCatalog = nil
        allAlbumsCachedAt = nil
        allAlbumsInFlight?.task.cancel()
        allAlbumsInFlight = nil
        invalidateStarredCache()
        artistsByName = nil
        artistIndexTask?.cancel()
        artistIndexTask = nil
        Logger.library.debug("[CLIENT] cache invalidated")
    }

    func artists() async throws -> [ArtistIndex] {
        try await read { try await $0.getArtists() }
    }

    func artist(id: String) async throws -> ArtistID3 {
        let client = try await client()
        let token = try token()
        if let cached = artistDetailCache.value(forKey: id) { return cached }
        if let existing = artistInFlight[id] {
            let result = try await existing.task.value
            try await requireCurrent(token)
            return result
        }
        let flight = Flight(task: Task { try await client.getArtist(id: id) })
        artistInFlight[id] = flight
        defer { if artistInFlight[id]?.id == flight.id { artistInFlight[id] = nil } }
        let result = try await flight.task.value
        try await requireCurrent(token)
        artistDetailCache.insert(result, forKey: id, cost: 1 + (result.album?.count ?? 0))
        return result
    }

    func album(id: String) async throws -> AlbumID3 {
        let client = try await client()
        let token = try token()
        if let cached = albumDetailCache.value(forKey: id) { return cached }
        if let existing = albumInFlight[id] {
            let result = try await existing.task.value
            try await requireCurrent(token)
            return result
        }
        let flight = Flight(task: Task { try await client.getAlbum(id: id) })
        albumInFlight[id] = flight
        defer { if albumInFlight[id]?.id == flight.id { albumInFlight[id] = nil } }
        let result = try await flight.task.value
        try await requireCurrent(token)
        albumDetailCache.insert(result, forKey: id, cost: 1 + (result.song?.count ?? 0))
        return result
    }

    func albumInfo(id: String) async throws -> AlbumInfo {
        try await read { try await $0.getAlbumInfo2(id: id) }
    }

    func albumCopyright(id: String, songIDs: [String]) async -> String? {
        guard !songIDs.isEmpty else { return nil }
        do {
            let client = try await client()
            let token = try token()
            if let cached = copyrightCache.value(forKey: id) { return cached.text }
            if let flight = copyrightFlights[id] {
                let result = try await flight.task.value
                try await requireCurrent(token)
                return result?.text
            }
            let context = try await serverService.requestContext(serverID: token.identity.serverID)
            let snapshot = await activeServerSnapshot()
            guard let snapshot, let baseURL = URL(string: snapshot.baseURL), !context.credentials.password.isEmpty else { return nil }
            try await requireCurrent(token)
            guard context.identity == token.identity else { return nil }
            // requestContext suspends: another album view may have installed the
            // shared flight while credentials were being resolved.
            if let existing = copyrightFlights[id] {
                let result = try await existing.task.value
                try await requireCurrent(token)
                return result?.text
            }
            let flight = Flight(task: Task(priority: .utility) { () -> CopyrightResult? in
                do {
                    let features = try await client.loadCapabilities()
                    guard features.serverType?.lowercased() == "navidrome" else { return CopyrightResult(text: nil) }
                    let api = NavidromeNativeAPI(transport: CustomHeadersTransport(headers: context.credentials.customHeaders))
                    let jwt = try await api.authenticate(baseURL: baseURL, username: snapshot.username, password: context.credentials.password)
                    // One album lookup, bounded to its first three tracks. File inspection
                    // is an optional read, subject to the account's existing permissions.
                    for songID in songIDs.prefix(3) {
                        if Task.isCancelled { throw CancellationError() }
                        if let credit = try await api.songCopyright(baseURL: baseURL, token: jwt, songID: songID) { return CopyrightResult(text: credit) }
                        let inspectionBlocked = self.copyrightInspectionCooldown.map {
                            $0.identity == token.identity && $0.expires > ContinuousClock().now
                        } ?? false
                        if !inspectionBlocked {
                            do {
                                if let credit = try await api.songCopyright(baseURL: baseURL, token: jwt, songID: songID, inspect: true) { return CopyrightResult(text: credit) }
                            } catch NavidromeNativeAPIError.metadataRequestFailed(let status) where [403, 404].contains(status) {
                                try await self.requireCurrent(token)
                                let retryAt = ContinuousClock().now.advanced(by: .seconds(900))
                                self.copyrightInspectionCooldown = (token.identity, retryAt)
                            }
                        }
                    }
                } catch { return nil }
                return CopyrightResult(text: nil)
            })
            copyrightFlights[id] = flight
            defer { if copyrightFlights[id]?.id == flight.id { copyrightFlights[id] = nil } }
            let result = try await withTaskCancellationHandler { try await flight.task.value } onCancel: { flight.task.cancel() }
            try await requireCurrent(token)
            if Task.isCancelled { throw CancellationError() }
            if let result { copyrightCache.insert(result, forKey: id, cost: 1) }
            return result?.text
        } catch { return nil }
    }

    func playlists() async throws -> [Playlist] {
        try await read { try await $0.getPlaylists() }
    }

    func playlist(id: String) async throws -> PlaylistWithSongs {
        try await read { try await $0.getPlaylist(id: id) }
    }

    func search(_ query: String) async throws -> SearchResult3 {
        try await read { try await $0.search3(query) }
    }

    func search(_ query: String, page: SearchPageRequest) async throws -> SearchResult3 {
        try await read { try await $0.search3(
            query,
            artistCount: page.artistCount, artistOffset: page.artistOffset,
            albumCount: page.albumCount, albumOffset: page.albumOffset,
            songCount: page.songCount, songOffset: page.songOffset
        ) }
    }

    func song(id: String) async throws -> Song {
        try await read { try await $0.getSong(id: id) }
    }

    func librarySongs(offset: Int, count: Int) async throws -> [Song] {
        try await read { try await $0.search3("", artistCount: 0, albumCount: 0,
                                   songCount: count, songOffset: offset).song ?? [] }
    }

    func coverArtURL(id: String, size: Int?) async -> URL? {
        // No client (signed out or mid-switch) simply means no URL.
        let api = try? await client()
        return api?.coverArtURL(id: id, size: size)
    }

    func streamURL(songId: String) async -> URL? {
        let api = try? await client()
        return api?.streamURL(id: songId)
    }

    private func invalidateStarredCache() {
        starred2Generation &+= 1
        starred2InFlight = nil
        starred2Cached = nil
        starred2CachedAt = nil
    }

    func star(songIds: [String], albumIds: [String], artistIds: [String]) async throws {
        let client = try await client()
        let token = try token()
        invalidateStarredCache()
        defer { if token.generation == cacheGeneration { invalidateStarredCache() } }
        try await client.star(songIds: songIds, albumIds: albumIds, artistIds: artistIds)
        try await requireCurrent(token)
    }

    func unstar(songIds: [String], albumIds: [String], artistIds: [String]) async throws {
        let client = try await client()
        let token = try token()
        invalidateStarredCache()
        defer { if token.generation == cacheGeneration { invalidateStarredCache() } }
        try await client.unstar(songIds: songIds, albumIds: albumIds, artistIds: artistIds)
        try await requireCurrent(token)
    }

    func getStarred2() async throws -> Starred2 {
        let client = try await client()
        if let cached = starred2Cached, let at = starred2CachedAt,
           Date().timeIntervalSince(at) < Self.starred2TTL { return cached }
        let token = try token()
        let generation = starred2Generation
        if let existing = starred2InFlight {
            let result = try await existing.task.value
            try await requireCurrent(token)
            guard generation == starred2Generation else { throw CancellationError() }
            return result
        }
        let flightID = UUID()
        let task = Task<Starred2, Error> { try await client.getStarred2() }
        starred2InFlight = (flightID, task)
        defer { if starred2InFlight?.id == flightID { starred2InFlight = nil } }
        let result = try await task.value
        if Task.isCancelled { throw CancellationError() }
        // A mutation may finish while this older request is still in transit.
        try await requireCurrent(token)
        guard generation == starred2Generation else { throw CancellationError() }
        starred2Cached = result
        starred2CachedAt = Date()
        return result
    }

    func savePlayQueue(songIds: [String], currentIndex: Int, positionSeconds: Double) async throws {
        // TODO(v1.x): verify Navidrome savePlayQueue support; implement best-effort sync
    }

    func getPlayQueue() async throws -> SavedPlayQueue? {
        // TODO(v1.x): implement best-effort queue restore from server
        return nil
    }

    // MARK: - Artist tracks

    func fetchAllTracks(forArtistID artistID: String) async throws -> [DisplayableSong] {
        let discography = try await artist(id: artistID)
        let albums = (discography.album ?? []).sorted(by: Self.newestFirst)
        if albums.isEmpty { return [] }

        // The downloaded-track index is identical for every album in this request. Fetch it
        // once instead of making every child task scan SwiftData independently (an N+1 query
        // that became very visible for artists with large discographies).
        let downloadedIds: Set<String>
        if let activeID = await activeServerID() {
            downloadedIds = await downloadService.downloadedSongIds(serverId: activeID)
        } else {
            downloadedIds = []
        }

        var gathered: [(index: Int, songs: [DisplayableSong])] = []

        // At most five album requests run at once; each finished one starts the next.
        await withTaskGroup(of: (Int, [DisplayableSong]?).self) { pending in
            let firstWave = min(5, albums.count)
            var scheduled = 0
            while scheduled < firstWave {
                let position = scheduled
                let albumId = albums[position].id
                pending.addTask { await self.fetchAlbumTracks(albumId: albumId, index: position, downloadedIds: downloadedIds) }
                scheduled += 1
            }

            while let (position, tracks) = await pending.next() {
                if Task.isCancelled {
                    pending.cancelAll()
                    break
                }
                if let tracks { gathered.append((position, tracks)) }
                guard scheduled < albums.count else { continue }
                let upcoming = scheduled
                let albumId = albums[upcoming].id
                pending.addTask { await self.fetchAlbumTracks(albumId: albumId, index: upcoming, downloadedIds: downloadedIds) }
                scheduled += 1
            }
        }

        if Task.isCancelled { throw CancellationError() }
        if gathered.isEmpty {
            Logger.library.error("[ARTIST-TRACKS] all fetches failed artistId=\(artistID, privacy: .public)")
            throw LumaError.artistTracksUnavailable
        }

        let albumTotal = albums.count
        Logger.library.debug("[ARTIST-TRACKS] fetched \(gathered.count)/\(albumTotal) albums artistId=\(artistID, privacy: .public)")
        return gathered.sorted { $0.index < $1.index }.flatMap { $0.songs }
    }

    /// Newest release year first; albums without a year come last, ordered by name.
    nonisolated static func newestFirst(_ lhs: AlbumID3, _ rhs: AlbumID3) -> Bool {
        guard let leftYear = lhs.year else {
            return rhs.year == nil && lhs.name < rhs.name
        }
        guard let rightYear = rhs.year else { return true }
        return leftYear > rightYear
    }

    /// One album's tracks for `fetchAllTracks`, tagged with its position; nil tracks on failure.
    private func fetchAlbumTracks(albumId: String, index: Int, downloadedIds: Set<String>) async -> (Int, [DisplayableSong]?) {
        let tracks: [DisplayableSong]?
        do {
            let fetchedAlbum = try await album(id: albumId)
            tracks = (fetchedAlbum.song ?? []).map { entry in
                DisplayableSong(from: entry, isDownloaded: downloadedIds.contains(entry.id))
            }
        } catch let failure {
            Logger.library.error("[ARTIST-TRACKS] album \(albumId) fetch failed: \(failure.logSummary, privacy: .public)")
            tracks = nil
        }
        return (index, tracks)
    }

    // MARK: - Shared helpers

    private func activeServerSnapshot() async -> ServerSnapshot? {
        await MainActor.run { serverService.state.activeServer }
    }

    func activeServerID() async -> UUID? {
        await MainActor.run { serverService.state.activeServer?.id }
    }

    func isServerOnline() async -> Bool {
        await MainActor.run { serverService.state.isOnline }
    }

    nonisolated static func asDisplayable(_ songs: [Song]) -> [DisplayableSong] {
        songs.map { DisplayableSong(from: $0) }
    }

    // MARK: - Discover

    func submitListen(session: UUID, track: String, date: Date, account: ServerSnapshot) async {
        guard let replay else { await scrobble(songId: track, submission: true); return }
        do { try await replay.submit(session: session, track: track, date: date, account: account) }
        catch { Logger.library.debug("Confirmed scrobble submission deferred or unacknowledged") }
    }

    func scrobble(songId: String, submission: Bool) async {
        do {
            let api = try await client()
            try await api.scrobble(id: songId, submission: submission)
            Logger.library.debug("Scrobbled '\(songId, privacy: .public)' submission=\(submission)")
        } catch let failure {
            // Silent failure per Subsonic convention. Log at debug level only — scrobble errors
            // are common (network blips, auth races) and should never surface to the user.
            Logger.library.debug("Scrobble failed for '\(songId, privacy: .public)' submission=\(submission): \(failure.logSummary, privacy: .public)")
        }
    }

    // MARK: - Auto-extend similar backfill

    /// Most recent distinct seed values win; keep fan-out tiny so backfill never
    /// competes with audio streaming (full discography fetches caused underruns).
    nonisolated static let backfillMaxSeedArtists = 3
    nonisolated static let backfillMaxSeedGenres: Int = 3
    nonisolated static let backfillGenreFetchCount: Int = 100
    /// Newest albums only — never walk an entire discography during playback.
    nonisolated static let backfillMaxAlbumsPerArtist = 3
    nonisolated static let backfillAlbumConcurrency = 2
}
