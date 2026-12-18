// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import OSLog
import SwiftSonic

/// Lightweight local catalog index for faster search + AI context.
/// Persists songs, artists, albums and playlists per server; search never needs a catalog request.

extension LibraryIndexService {
    func rebuild(using library: any LibraryServiceProtocol) {
        startIndexTask(using: library, refreshExisting: true)
    }

    func startIndexTask(using library: any LibraryServiceProtocol, refreshExisting: Bool) {
        indexTask?.cancel()
        generation &+= 1
        isPreparing = true
        lastError = nil
        lastBuildSucceeded = false
        let token = generation
        let revision = accountRevision()
        indexTaskServerID = serverID()
        indexTaskRevision = revision
        // Preparation is background work. Running it at the caller's priority (often
        // `.userInitiated` from a view task) let a large catalog's decode and
        // tokenisation compete with scrolling and audio. The install is still awaited,
        // so progress and completion timing do not change.
        indexTask = Task(priority: .utility) { [weak self] in
            await self?.runRebuild(using: library, token: token, revision: revision, refreshExisting: refreshExisting)
        }
    }

    func clear() {
        playlistRefreshTask?.cancel()
        playlistRefreshTask = nil
        installedSnapshot = nil; installedRevision = nil
        variants = AtmosVariantCatalogue()
        detailVariants = [:]
        detailServerID = nil
        indexTask?.cancel()
        indexTask = nil
        indexTaskServerID = nil
        generation &+= 1
        // Logout clears every account; keep no persisted catalog from a previously selected server.
        if let directory, FileManager.default.fileExists(atPath: directory.path) {
            do { try FileManager.default.removeItem(at: directory) }
            catch { Logger.library.error("Unable to clear stored library indexes: \(error.logSummary, privacy: .public)") }
        }
        loadedServerID = nil
        persistedIndexDate = nil
        songs = []
        songTokens = []
        artistTokens = []; albumTokens = []; playlistTokens = []
        artists = []
        albums = []
        playlists = []
        entryCount = 0
        lastIndexedAt = nil
        isIndexing = false
        progress = 0
        isPreparing = false
        lastError = nil
        lastBuildSucceeded = false
    }

    func refreshPlaylistMetadata(using service: any PlaylistServiceProtocol) {
        playlistRefreshTask?.cancel()
        let revision = accountRevision(), server = serverID()
        playlistRefreshTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            do {
                try await Task.sleep(for: .milliseconds(400))
                await self.indexTask?.value
                guard revision == self.accountRevision(), server == self.serverID(),
                      var snapshot = self.searchableSnapshot else { return }
                let token = self.generation
                let list = try await service.listPlaylists()
                snapshot.playlists = list.map {
                    IndexedPlaylist(id: $0.id, name: $0.name, coverArtId: $0.coverArt,
                        summary: $0.comment, trackCount: $0.songCount, owner: $0.owner)
                }
                snapshot.date = Date()
                let updated = snapshot, file = self.catalogURL
                let prepared = try await Task.detached(priority: .utility) {
                    try Task.checkCancellation()
                    let tokens = updated.playlists.map { HangulRomanization.searchTokens($0.name) }
                    var staged: URL?
                    if let file {
                        let output = file.deletingLastPathComponent().appendingPathComponent(".catalog-\(UUID()).sqlite")
                        do {
                            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.copyItem(at: file, to: output) }
                            try LibraryCatalogStore.save(updated, to: output)
                            staged = output
                        } catch { StagedFileWrite.discard(output); throw error }
                    }
                    return (tokens, staged)
                }.value
                defer { if let staged = prepared.1 { StagedFileWrite.discard(staged) } }
                guard !Task.isCancelled, token == self.generation, revision == self.accountRevision(), server == self.serverID() else { return }
                if let staged = prepared.1, let file { try StagedFileWrite.commit(staged, to: file) }
                self.installedSnapshot = updated
                self.playlists = updated.playlists
                self.playlistTokens = prepared.0
                self.lastIndexedAt = updated.date
                if file != nil { self.persistedIndexDate = updated.date }
                self.entryCount = self.artists.count + self.albums.count + self.playlists.count + self.songs.count
                if let server { self.onSnapshot?(updated, server) }
            } catch is CancellationError {
            } catch { Logger.library.error("Playlist metadata refresh failed") }
        }
    }

    @discardableResult
    func rebuildAndWait(using library: any LibraryServiceProtocol) async -> Bool {
        rebuild(using: library)
        await indexTask?.value
        return lastBuildSucceeded
    }

    func ensureIndexed(using library: any LibraryServiceProtocol) {
        if loadedServerID == serverID(), installedRevision == accountRevision(), lastIndexedAt != nil { return }
        if indexTask != nil, indexTaskServerID == serverID(), indexTaskRevision == accountRevision() { return }
        if lastError != nil, loadedServerID == serverID(), indexTaskRevision == accountRevision() { return }
        startIndexTask(using: library, refreshExisting: false)
    }

    @discardableResult
    func ensureIndexedAndWait(using library: any LibraryServiceProtocol) async -> Bool {
        ensureIndexed(using: library)
        await indexTask?.value
        return hasUsableIndex
    }

    func loadPersistedSnapshot(serverID expectedServerID: UUID, scope expectedScope: String) async -> Snapshot? {
        guard serverID() == expectedServerID, cacheScope() == expectedScope,
              let file = directory?.appendingPathComponent("\(expectedServerID)-\(expectedScope).sqlite") else {
            return nil
        }
        let token = generation
        let stored = await Task.detached(priority: .utility) {
            try? LibraryCatalogStore.load(from: file)
        }.value
        guard token == generation, serverID() == expectedServerID, cacheScope() == expectedScope,
              !Task.isCancelled else { return nil }
        return stored
    }

    func install(_ snapshot: Snapshot, token: UInt64, server: UUID?, revision: UInt64) async -> Bool {
        // Reopen the persisted search tokens without repeating romanization at launch.
        let tokenStore = persistedIndexDate == snapshot.date ? catalogURL : nil
        let worker = Task.detached(priority: .utility) {
            let catalog = snapshot.albumCatalog ?? snapshot.albums.map {
                AlbumID3(id: $0.id, name: $0.name, songCount: 0, duration: 0, artist: $0.artist, coverArt: $0.coverArtId)
            }
            let catalogByID = Dictionary(catalog.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
            let storedMatches = snapshot.atmosMatchingVersion == AtmosVariantCatalogue.matchingVersion ? snapshot.atmosMatches : nil
            let variants = AtmosVariantCatalogue(songs: snapshot.songs, albums: catalog, storedMatches: storedMatches)
            let songRelations = Dictionary(grouping: snapshot.songs.compactMap { song -> (String, DisplayableSong)? in
                guard let albumID = song.albumId else { return nil }
                return (albumID, song)
            }, by: \.0).mapValues { songs in
                var ids = Set<String>()
                var names = Set<String>()
                for song in songs.map(\.1) {
                    if let id = song.artistId, !id.isEmpty { ids.insert(id) }
                    if let name = song.artist?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { names.insert(name) }
                }
                return (ids.sorted(), names.sorted())
            }
            let presented = AtmosAlbumPolicy.presented(catalog).map {
                let relation = songRelations[$0.id] ?? ([], [])
                return IndexedAlbum(id: $0.id, name: $0.name, artist: $0.artist,
                    artistId: $0.artistId, albumArtistIDs: ($0.artists ?? []).map(\.id), relatedArtistIDs: relation.0,
                    relatedArtistNames: relation.1, coverArtId: $0.coverArt)
            }
            let storedTokens = tokenStore.flatMap { try? LibraryCatalogStore.storedTokens(at: $0) } ?? [:]
            func tokenize<T>(_ values: [T], kind: String, id: (T) -> String, text: (T) -> String) throws -> [[String]] {
                var result: [[String]] = []
                result.reserveCapacity(values.count)
                for value in values {
                    try Task.checkCancellation()
                    result.append(storedTokens[kind]?[id(value)] ?? HangulRomanization.searchTokens(text(value)))
                }
                return result
            }
            return (try tokenize(snapshot.artists, kind: "artist", id: { $0.id }) { $0.name },
                    try tokenize(presented, kind: "album", id: { $0.id }) {
                        [$0.name, $0.artist ?? "", $0.relatedArtistNames.joined(separator: " ")].joined(separator: " ")
                    },
                    try tokenize(snapshot.playlists, kind: "playlist", id: { $0.id }) { $0.name },
                    try tokenize(snapshot.songs, kind: "song", id: { $0.id }) {
                        let albumArtist = $0.albumId.flatMap { catalogByID[$0]?.artist } ?? ""
                        return [$0.title, $0.artist ?? "", albumArtist, $0.albumName ?? "", $0.librarySearchDetails].joined(separator: " ")
                    }, variants, presented)
        }
        guard let tokens = try? await withTaskCancellationHandler(operation: {
            try await worker.value
        }, onCancel: { worker.cancel() }) else { return false }
        guard token == generation, server == serverID(), revision == accountRevision(), !Task.isCancelled else { return false }
        artists = snapshot.artists
        albums = tokens.5
        variants = tokens.4
        detailVariants = [:]
        detailServerID = nil
        playlists = snapshot.playlists
        songs = snapshot.songs
        (artistTokens, albumTokens, playlistTokens, songTokens) = (tokens.0, tokens.1, tokens.2, tokens.3)
        entryCount = artists.count + albums.count + playlists.count + songs.count
        lastIndexedAt = snapshot.date
        installedSnapshot = snapshot
        installedRevision = revision
        // Loaded here too, so Siri and search have the names without a window.
        if directory != nil, let server, let scope = cacheScope() {
            LocalizedTitles.shared.setLibrary(serverID: server, scope: scope,
                                              albums: snapshot.albumCatalog ?? [], songs: snapshot.songs)
        }
        if let server { onSnapshot?(snapshot, server) }
        // A persisted snapshot restored from disk is just as usable as a freshly fetched
        // one. Mark the schema here (not only after a network rebuild) so choosing
        // "Download Later" cannot bring the onboarding preparation screen back on the
        // next launch.
        LibraryIndexSchema.markPrepared()
        RuntimeDiagnostics.mark(.libraryReady)
        return true
    }

    func runRebuild(using library: any LibraryServiceProtocol, token: UInt64, revision: UInt64, refreshExisting: Bool) async {
        guard token == generation, revision == accountRevision(), !Task.isCancelled else { return }
        let syncTrace = DiagnosticsCenter.shared.begin(.librarySync)
        defer {
            let result: DiagnosticsResult = Task.isCancelled ? .cancelled
                : (lastError == nil && lastIndexedAt != nil ? .success : .failure)
            syncTrace.finish(result)
        }
        let id = serverID()
        if loadedServerID != id || (installedRevision != nil && installedRevision != revision) {
            variants = AtmosVariantCatalogue()
            artists = []; albums = []; playlists = []; songs = []; songTokens = []
            artistTokens = []; albumTokens = []; playlistTokens = []
            entryCount = 0; lastIndexedAt = nil; installedSnapshot = nil; installedRevision = nil
        }
        loadedServerID = id
        if isIndexing { isIndexing = false }
        progress = 0
        defer {
            if token == generation {
                if isIndexing { isIndexing = false }
                isPreparing = false
                indexTask = nil
                indexTaskServerID = nil
            }
        }
        let file = catalogURL
        let scope = cacheScope()
        let migrationKey = "luma.libraryIndex.accountScope." + (id?.uuidString ?? "none")
        let previousScope = defaults.string(forKey: migrationKey)
        let canMigrateLegacy = scope == nil || previousScope == nil || previousScope == scope
        let legacyFile = canMigrateLegacy ? id.flatMap { directory?.appendingPathComponent("\($0).json") } : nil
        let legacySQLite = canMigrateLegacy && scope != nil ? id.flatMap { directory?.appendingPathComponent("\($0).sqlite") } : nil
        if let scope { defaults.set(scope, forKey: migrationKey) }
        if lastIndexedAt == nil, let file {
            let (stored, alreadySQLite) = await Task.detached(priority: .utility) { () -> (Snapshot?, Bool) in
                if let stored = try? LibraryCatalogStore.load(from: file) { return (stored, true) }
                if let legacySQLite, let stored = try? LibraryCatalogStore.load(from: legacySQLite) { return (stored, false) }
                guard let legacyFile, let data = try? Data(contentsOf: legacyFile),
                      let stored = try? JSONDecoder().decode(Snapshot.self, from: data) else { return (nil, false) }
                return (stored, false)
            }.value
            guard token == generation, revision == accountRevision(), id == serverID(), !Task.isCancelled else { return }
            if let stored {
                // Migrate a legacy JSON without fetching the server or deleting its backup.
                if !alreadySQLite {
                    let staged = try? await Task.detached(priority: .utility) {
                        let staged = file.deletingLastPathComponent().appendingPathComponent(".catalog-\(UUID()).sqlite")
                        do { try LibraryCatalogStore.save(stored, to: staged); return staged }
                        catch { StagedFileWrite.discard(staged); throw error }
                    }.value
                    if let staged {
                        defer { StagedFileWrite.discard(staged) }
                        guard token == generation, revision == accountRevision(), id == serverID(), !Task.isCancelled else { return }
                        try? StagedFileWrite.commit(staged, to: file)
                    }
                }
                persistedIndexDate = FileManager.default.fileExists(atPath: file.path) ? stored.date : nil
                guard await install(stored, token: token, server: id, revision: revision) else { return }
                progress = 1
            }
        }
        if !refreshExisting, lastIndexedAt != nil {
            lastBuildSucceeded = true
            return
        }
        guard networkAvailable() else {
            if lastIndexedAt == nil { lastError = .noNetwork }
            return
        }
        isIndexing = true
        progress = 0
        do {
            async let artistsTask = library.artists()
            async let albumsTask = library.albumsForIndex()
            async let playlistsTask = library.playlists()
            let artistIndexes = try await artistsTask
            let albumList = try await albumsTask
            let playlistList = try await playlistsTask
            var songPages: [[Song]] = []
            var seen = Set<String>()
            var offset = 0
            while true {
                try Task.checkCancellation()
                guard token == generation, revision == accountRevision(), id == serverID() else { return }
                let page = try await library.librarySongs(offset: offset, count: 500)
                let fresh = page.filter { seen.insert($0.id).inserted }
                guard !fresh.isEmpty else { break }
                songPages.append(fresh)
                offset += page.count
                // Some servers cap counts below the request. Stop on empty/repeated data, not a short page.
            }
            try Task.checkCancellation()
            guard token == generation, revision == accountRevision(), id == serverID() else { return }
            // Building `DisplayableSong`, artist and album rows is proportional to the
            // whole catalog and used to run on the main actor. On a large library that
            // turned each page into a frame hitch exactly while the preparation screen
            // was animating. Assemble the immutable snapshot off the main actor instead;
            // only the final install and its observation changes stay on the main actor.
            let rawArtists = artistIndexes
            let rawAlbums = albumList
            let rawPlaylists = playlistList
            let rawSongPages = songPages
            let snapshot = try await Task.detached(priority: .utility) { () throws -> Snapshot in
                var indexedSongs: [DisplayableSong] = []
                indexedSongs.reserveCapacity(rawSongPages.reduce(0) { $0 + $1.count })
                for page in rawSongPages {
                    try Task.checkCancellation()
                    indexedSongs.append(contentsOf: page.map { DisplayableSong(from: $0) })
                }
                try Task.checkCancellation()
                return Snapshot(
                    artists: rawArtists.flatMap(\.artist).map {
                        IndexedArtist(id: $0.id, name: $0.name, coverArtId: $0.coverArt)
                    },
                    albums: rawAlbums.map {
                        IndexedAlbum(id: $0.id, name: $0.name, artist: $0.artist,
                            artistId: $0.artistId, albumArtistIDs: ($0.artists ?? []).map(\.id), coverArtId: $0.coverArt)
                    },
                    playlists: rawPlaylists.map {
                        IndexedPlaylist(id: $0.id, name: $0.name, coverArtId: $0.coverArt,
                            summary: $0.comment, trackCount: $0.songCount, owner: $0.owner)
                    },
                    songs: indexedSongs, date: Date(), albumCatalog: rawAlbums
                )
            }.value
            try Task.checkCancellation()
            guard token == generation, revision == accountRevision(), id == serverID() else { return }
            var snapshotToPersist = snapshot
            guard await install(snapshot, token: token, server: id, revision: revision) else { return }
            snapshotToPersist.atmosMatches = variants.matches
            snapshotToPersist.atmosMatchingVersion = AtmosVariantCatalogue.matchingVersion
            progress = 1
            if let file {
                // Encode and bulk-write on a worker. Only the atomic rename runs with the
                // MainActor generation check, so logout cannot be followed by an old file commit.
                let snapshotToWrite = snapshotToPersist
                let staged = try await Task.detached(priority: .utility) {
                    let staged = file.deletingLastPathComponent().appendingPathComponent(".catalog-\(UUID()).sqlite")
                    do {
                        if (try? LibraryCatalogStore.load(from: file)) != nil { try FileManager.default.copyItem(at: file, to: staged) }
                        try LibraryCatalogStore.save(snapshotToWrite, to: staged)
                        return staged
                    } catch { StagedFileWrite.discard(staged); throw error }
                }.value
                defer { Task.detached(priority: .utility) { StagedFileWrite.discard(staged) } }
                guard token == generation, revision == accountRevision(), id == serverID(), !Task.isCancelled else { return }
                try StagedFileWrite.commit(staged, to: file)
                persistedIndexDate = snapshotToPersist.date
            }
            lastBuildSucceeded = true
        } catch is CancellationError {
        } catch {
            guard token == generation, revision == accountRevision(), id == serverID(), !Task.isCancelled,
                  (error as? URLError)?.code != .cancelled else { return }
            lastError = UserFacingError.from(error)
            Logger.library.debug("Library index rebuild failed: \(error.logSummary, privacy: .public)")
        }
    }
}
