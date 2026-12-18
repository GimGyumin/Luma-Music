// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import SQLite3
import SwiftSonic

/// One SQLite catalog per account. Connections are short lived and work runs off MainActor.
/// Complete snapshots reconcile rows transactionally; unchanged payloads keep their search index.
nonisolated enum LibraryCatalogStore {
    struct StoreError: Error { let message: String }
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private static func open(_ url: URL) throws -> OpaquePointer {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
              let db else { if let db { sqlite3_close(db) }; throw StoreError(message: "Cannot open catalog") }
        sqlite3_busy_timeout(db, 5000)
        do {
            // Short-lived connections are the norm, but Save and Search can overlap with
            // a UI read. WAL lets a reader keep its snapshot while the writer commits; the
            // transactional snapshot replace remains the only mutation path.
            try exec(db, "PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA foreign_keys=ON")
            try exec(db, """
                CREATE TABLE IF NOT EXISTS metadata (key TEXT PRIMARY KEY, payload TEXT NOT NULL);
                CREATE TABLE IF NOT EXISTS entries (kind TEXT NOT NULL, id TEXT NOT NULL, ordinal INTEGER NOT NULL,
                    payload TEXT NOT NULL, terms TEXT NOT NULL, visible INTEGER NOT NULL DEFAULT 1, PRIMARY KEY(kind,id));
                CREATE VIRTUAL TABLE IF NOT EXISTS search USING fts5(terms, tokenize='trigram');
                CREATE TRIGGER IF NOT EXISTS entries_ai AFTER INSERT ON entries BEGIN
                    INSERT INTO search(rowid,terms) VALUES(new.rowid,new.terms); END;
                CREATE TRIGGER IF NOT EXISTS entries_ad AFTER DELETE ON entries BEGIN
                    DELETE FROM search WHERE rowid=old.rowid; END;
                CREATE TRIGGER IF NOT EXISTS entries_au AFTER UPDATE OF terms ON entries WHEN old.terms != new.terms BEGIN
                    DELETE FROM search WHERE rowid=old.rowid;
                    INSERT INTO search(rowid,terms) VALUES(new.rowid,new.terms); END;
                """)
            try installRelationshipIndex(db)
            try installSearchColumns(db)
            return db
        } catch { sqlite3_close(db); throw error }
    }
    /// Adds the precomputed title key that ranking orders by. Older catalogs get the
    /// column on first open; `save` fills it (and re-tokenizes once) so ranking never
    /// pays for `lower(json_extract(payload,'$.title'))` on every candidate row.
    private static func installSearchColumns(_ db: OpaquePointer) throws {
        func hasTitleKey() throws -> Bool {
            let check = try statement(db, "SELECT 1 FROM pragma_table_info('entries') WHERE name = 'title_key'")
            defer { sqlite3_finalize(check) }
            switch sqlite3_step(check) {
            case SQLITE_ROW: return true
            case SQLITE_DONE: return false
            default: throw StoreError(message: String(cString: sqlite3_errmsg(db)))
            }
        }
        guard try !hasTitleKey() else { return }
        try exec(db, "BEGIN IMMEDIATE")
        do {
            // A concurrent reader or writer may already have upgraded this catalog.
            if try !hasTitleKey() {
                try exec(db, "ALTER TABLE entries ADD COLUMN title_key TEXT NOT NULL DEFAULT ''")
            }
            try exec(db, "COMMIT")
        } catch {
            try? exec(db, "ROLLBACK")
            throw error
        }
    }

    /// Bumped whenever the token rules change so an existing catalog is re-tokenized once.
    private static let termsVersion = "4"

    private static func storedTermsVersion(_ db: OpaquePointer) throws -> String? {
        let stmt = try statement(db, "SELECT payload FROM metadata WHERE key='terms_version'")
        defer { sqlite3_finalize(stmt) }
        return sqlite3_step(stmt) == SQLITE_ROW ? string(stmt, 0) : nil
    }
    /// Upgrade previously saved catalogs in place and maintain the same credit edges on updates.
    private static func installRelationshipIndex(_ db: OpaquePointer) throws {
        let check = try statement(db, "SELECT 1 FROM sqlite_master WHERE name='search_credit_insert'")
        let installed = sqlite3_step(check) == SQLITE_ROW
        sqlite3_finalize(check)
        guard !installed else { return }
        func credits(_ payload: String) -> String {
            """
            SELECT json_extract(\(payload),'$.artistId') AS artist UNION
            SELECT value FROM json_each(\(payload),'$.albumArtistIDs') UNION
            SELECT json_extract(value,'$.id') FROM json_each(\(payload),'$.albumArtists') UNION
            SELECT json_extract(value,'$.id') FROM json_each(\(payload),'$.contributingArtists')
            """
        }
        let insert = """
            INSERT OR IGNORE INTO search_credit(artist,kind,id)
            SELECT artist,new.kind,new.id FROM (\(credits("new.payload"))) WHERE artist IS NOT NULL;
            """
        try exec(db, "BEGIN IMMEDIATE")
        do {
            try exec(db, """
                CREATE TABLE IF NOT EXISTS search_credit(artist TEXT,kind TEXT,id TEXT,PRIMARY KEY(artist,kind,id)) WITHOUT ROWID;
                CREATE INDEX IF NOT EXISTS search_credit_entry ON search_credit(kind,id);
                CREATE INDEX IF NOT EXISTS search_track_album ON entries(json_extract(payload,'$.albumId')) WHERE kind='song';
                INSERT OR IGNORE INTO search_credit
                    SELECT j.value,e.kind,e.id FROM entries e, json_each(
                        (SELECT json_group_array(artist) FROM (\(credits("e.payload"))) WHERE artist IS NOT NULL)
                    ) j WHERE e.kind IN ('song','album');
                CREATE TRIGGER IF NOT EXISTS search_credit_insert AFTER INSERT ON entries WHEN new.kind IN ('song','album')
                    BEGIN \(insert) END;
                CREATE TRIGGER IF NOT EXISTS search_credit_update AFTER UPDATE OF payload ON entries
                    WHEN new.kind IN ('song','album') AND old.payload!=new.payload BEGIN
                    DELETE FROM search_credit WHERE kind=old.kind AND id=old.id;
                    \(insert) END;
                CREATE TRIGGER IF NOT EXISTS search_credit_delete AFTER DELETE ON entries BEGIN
                    DELETE FROM search_credit WHERE kind=old.kind AND id=old.id; END;
                COMMIT
                """)
        } catch { try? exec(db, "ROLLBACK"); throw error }
    }

    private static func exec(_ db: OpaquePointer, _ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw StoreError(message: String(cString: sqlite3_errmsg(db))) }
    }
    private static func statement(_ db: OpaquePointer, _ sql: String) throws -> OpaquePointer {
        var value: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &value, nil) == SQLITE_OK, let value else {
            throw StoreError(message: String(cString: sqlite3_errmsg(db)))
        }
        return value
    }
    private static func bind(_ value: String, to stmt: OpaquePointer, at index: Int32) {
        _ = value.withCString { sqlite3_bind_text(stmt, index, $0, -1, transient) }
    }
    private static func string(_ stmt: OpaquePointer, _ column: Int32) -> String {
        sqlite3_column_text(stmt, column).map { String(cString: $0) } ?? ""
    }
    private static func run(_ db: OpaquePointer, _ stmt: OpaquePointer) throws {
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw StoreError(message: String(cString: sqlite3_errmsg(db))) }
    }

    static func songs(creditedTo artistID: String, at url: URL) throws -> [DisplayableSong] {
        let db = try open(url)
        defer { sqlite3_close(db) }
        let stmt = try statement(db, """
            WITH credited(kind,id) AS (
                SELECT kind,id FROM search_credit WHERE artist=?
            ), related(id) AS (
                SELECT id FROM credited WHERE kind='song' UNION
                SELECT id FROM entries WHERE kind='song' AND json_extract(payload,'$.albumId') IN
                    (SELECT id FROM credited WHERE kind='album')
            )
            SELECT e.payload FROM related JOIN entries e USING(id)
            WHERE e.kind='song' AND e.visible=1 ORDER BY e.ordinal,e.id
            """)
        defer { sqlite3_finalize(stmt) }
        bind(artistID, to: stmt, at: 1)
        let decoder = JSONDecoder()
        var songs: [DisplayableSong] = []
        var status = sqlite3_step(stmt)
        while status == SQLITE_ROW {
            try Task.checkCancellation()
            songs.append(try decoder.decode(DisplayableSong.self, from: Data(string(stmt, 0).utf8)))
            status = sqlite3_step(stmt)
        }
        guard status == SQLITE_DONE else { throw StoreError(message: String(cString: sqlite3_errmsg(db))) }
        return songs
    }

    static func storedTokens(at url: URL) throws -> [String: [String: [String]]] {
        let db = try open(url); defer { sqlite3_close(db) }
        let stmt = try statement(db, "SELECT kind,id,terms FROM entries")
        defer { sqlite3_finalize(stmt) }
        var result: [String: [String: [String]]] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            result[string(stmt, 0), default: [:]][string(stmt, 1)] = string(stmt, 2).components(separatedBy: "\n")
        }
        return result
    }

    static func save(_ snapshot: LibraryIndexService.Snapshot, to url: URL) throws {
        let measurement = SpotlightWorkMeasurement("sqlite_save")
        defer { measurement.end(count: snapshot.songs.count) }
        let db = try open(url); defer { sqlite3_close(db) }
        // A token rule change invalidates every stored posting list, so the whole catalog
        // is re-tokenized (and every title key filled) on the first save after an upgrade.
        let rebuildTerms = (try storedTermsVersion(db)) != Self.termsVersion
        try exec(db, "BEGIN IMMEDIATE; CREATE TEMP TABLE seen(kind TEXT, id TEXT, PRIMARY KEY(kind,id));")
        do {
            let columns = try statement(db, "PRAGMA table_info(entries)")
            var hasSearchText = false
            while sqlite3_step(columns) == SQLITE_ROW { hasSearchText = hasSearchText || string(columns, 1) == "search_text" }
            sqlite3_finalize(columns)
            if !hasSearchText { try exec(db, "ALTER TABLE entries ADD COLUMN search_text TEXT NOT NULL DEFAULT ''") }
            let upsert = try statement(db, """
                INSERT INTO entries(kind,id,ordinal,payload,terms,visible,search_text,title_key) VALUES(?,?,?,?,?,?,?,?)
                ON CONFLICT(kind,id) DO UPDATE SET ordinal=excluded.ordinal,payload=excluded.payload,
                    terms=excluded.terms,visible=excluded.visible,search_text=excluded.search_text,
                    title_key=excluded.title_key
                WHERE entries.payload != excluded.payload OR entries.ordinal != excluded.ordinal OR entries.visible != excluded.visible
                    OR entries.search_text != excluded.search_text OR entries.title_key != excluded.title_key
                    OR entries.terms != excluded.terms
                """)
            let seen = try statement(db, "INSERT OR IGNORE INTO seen VALUES(?,?)")
            let existing = try statement(db, "SELECT search_text,terms FROM entries WHERE kind=? AND id=?")
            defer { sqlite3_finalize(upsert); sqlite3_finalize(seen); sqlite3_finalize(existing) }
            let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
            func insert<T: Encodable>(_ values: [T], kind: String, id: (T) -> String, text: (T) -> String,
                                      key: (T) -> String, visible: (T) -> Bool = { _ in true }) throws {
                for (index, value) in values.enumerated() {
                    try Task.checkCancellation()
                    sqlite3_reset(upsert); sqlite3_clear_bindings(upsert)
                    bind(kind, to: upsert, at: 1); bind(id(value), to: upsert, at: 2)
                    sqlite3_bind_int64(upsert, 3, Int64(index))
                    let payload = String(decoding: try encoder.encode(value), as: UTF8.self)
                    sqlite3_reset(existing); bind(kind, to: existing, at: 1); bind(id(value), to: existing, at: 2)
                    // Derived artist names can change even when this row's payload does not.
                    let searchText = text(value)
                    let unchanged = !rebuildTerms && sqlite3_step(existing) == SQLITE_ROW && string(existing, 0) == searchText
                    let terms = unchanged ? string(existing, 1) : HangulRomanization.indexTokens(searchText).joined(separator: "\n")
                    bind(payload, to: upsert, at: 4)
                    bind(terms, to: upsert, at: 5)
                    sqlite3_bind_int(upsert, 6, visible(value) ? 1 : 0)
                    bind(searchText, to: upsert, at: 7)
                    bind(HangulRomanization.key(key(value)), to: upsert, at: 8)
                    try run(db, upsert)
                    sqlite3_reset(seen); bind(kind, to: seen, at: 1); bind(id(value), to: seen, at: 2); try run(db, seen)
                }
            }
            let presented = snapshot.albumCatalog.map { Set(AtmosAlbumPolicy.presented($0).map(\.id)) }
            let albumsByID = Dictionary((snapshot.albumCatalog ?? []).map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
            let songRelations = Dictionary(grouping: snapshot.songs.compactMap { song -> (String, DisplayableSong)? in
                guard let albumID = song.albumId else { return nil }
                return (albumID, song)
            }, by: \.0).mapValues { songs in
                var names = Set<String>()
                for song in songs.map(\.1) {
                    if let name = song.artist?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                        names.insert(name)
                    }
                }
                return names.sorted()
            }
            try insert(snapshot.artists, kind: "artist", id: { $0.id }, text: { $0.name }, key: { $0.name })
            try insert(snapshot.albums, kind: "album", id: { $0.id }, text: {
                [$0.name, $0.artist ?? "", songRelations[$0.id]?.joined(separator: " ") ?? ""].joined(separator: " ")
            }, key: { $0.name }, visible: { presented?.contains($0.id) ?? true })
            try insert(snapshot.playlists, kind: "playlist", id: { $0.id }, text: { $0.name }, key: { $0.name })
            try insert(snapshot.songs, kind: "song", id: { $0.id }, text: {
                let albumArtist = $0.albumId.flatMap { albumsByID[$0]?.artist } ?? ""
                return [$0.title, $0.artist ?? "", albumArtist, $0.albumName ?? "", $0.librarySearchDetails].joined(separator: " ")
            }, key: { $0.title })
            try exec(db, "DELETE FROM entries WHERE NOT EXISTS(SELECT 1 FROM seen WHERE seen.kind=entries.kind AND seen.id=entries.id)")
            var metadata = snapshot
            metadata.artists = []; metadata.albums = []; metadata.playlists = []; metadata.songs = []
            let stmt = try statement(db, "INSERT OR REPLACE INTO metadata VALUES(?,?)")
            defer { sqlite3_finalize(stmt) }
            bind("snapshot", to: stmt, at: 1)
            bind(String(decoding: try encoder.encode(metadata), as: UTF8.self), to: stmt, at: 2)
            try run(db, stmt)
            let version = try statement(db, "INSERT OR REPLACE INTO metadata VALUES(?,?)")
            defer { sqlite3_finalize(version) }
            bind("terms_version", to: version, at: 1)
            bind(Self.termsVersion, to: version, at: 2)
            try run(db, version)
            try Task.checkCancellation()
            try exec(db, "COMMIT")
        } catch { try? exec(db, "ROLLBACK"); throw error }
    }

    static func load(from url: URL) throws -> LibraryIndexService.Snapshot? {
        let measurement = SpotlightWorkMeasurement("sqlite_snapshot")
        defer { measurement.end() }
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let db = try open(url); defer { sqlite3_close(db) }
        let stmt = try statement(db, "SELECT payload FROM metadata WHERE key='snapshot'")
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        let decoder = JSONDecoder()
        var snapshot = try decoder.decode(LibraryIndexService.Snapshot.self, from: Data(string(stmt, 0).utf8))
        func rows<T: Decodable>(_ kind: String, as: T.Type) throws -> [T] {
            let stmt = try statement(db, "SELECT payload FROM entries WHERE kind=? ORDER BY ordinal")
            defer { sqlite3_finalize(stmt) }; bind(kind, to: stmt, at: 1)
            var rows: [T] = []
            while sqlite3_step(stmt) == SQLITE_ROW { rows.append(try decoder.decode(T.self, from: Data(string(stmt, 0).utf8))) }
            return rows
        }
        snapshot.artists = try rows("artist", as: LibraryIndexService.IndexedArtist.self)
        snapshot.albums = try rows("album", as: LibraryIndexService.IndexedAlbum.self)
        snapshot.playlists = try rows("playlist", as: LibraryIndexService.IndexedPlaylist.self)
        snapshot.songs = try rows("song", as: DisplayableSong.self)
        return snapshot
    }

    static func search(_ query: String, limit: Int, at url: URL,
                       seed: LibraryIndexService.LocalHits? = nil) throws -> LibraryIndexService.LocalHits {
        let trace = DiagnosticsCenter.shared.begin(.ftsQuery)
        var succeeded = false
        defer {
            trace.finish(Task.isCancelled ? .cancelled : succeeded ? .success : .failure)
            if !succeeded, !Task.isCancelled { DiagnosticsCenter.shared.report(.database) }
        }
        let db = try open(url); defer { sqlite3_close(db) }
        sqlite3_progress_handler(db, 1000, { _ in Task.isCancelled ? 1 : 0 }, nil)
        // One read transaction keeps direct matches and relationship expansion on one snapshot.
        try exec(db, "BEGIN DEFERRED")
        defer { try? exec(db, "ROLLBACK") }
        var hits = LibraryIndexService.LocalHits(artists: [], albums: [], playlists: [])
        let tokens = HangulRomanization.searchTokens(query)
        guard limit > 0, !tokens.isEmpty else { succeeded = true; return hits }
        let terms = Array(Set(tokens)).sorted()
        let phrase = HangulRomanization.key(query)
        // One trigram scan covers every word long enough for FTS; shorter words (typed
        // 초성, two-letter fragments) are probed inside the stored token text. Token
        // coverage is computed from the same token text so multi-word queries still rank
        // by how many of their words the row carries. The title key is precomputed, so
        // ordering costs no `json_extract` + `lower` per candidate.
        func collect(_ words: [String], spelling: Bool) throws {
            guard !words.isEmpty else { return }
            let longWords = words.filter { $0.count >= 3 }
            let shortWords = words.filter { $0.count < 3 }
            var parts: [String] = []
            if !longWords.isEmpty {
                parts.append("SELECT rowid,rank AS relevance FROM search WHERE search MATCH ?")
            }
            if !shortWords.isEmpty {
                // Every short match has the same posting score. An OR keeps one row per
                // entry and scans visible entries once, even for several short terms.
                let anyShortWord = shortWords.map { _ in "instr(terms,?)>0" }.joined(separator: " OR ")
                parts.append("SELECT rowid,0 AS relevance FROM entries WHERE visible=1 AND (\(anyShortWord))")
            }
            guard !parts.isEmpty else { return }
            // A single short posting came from an exact instr() match. Rechecking its
            // terms for coverage does the same substring search on every winning row.
            let singleShort = words.count == 1 && longWords.isEmpty
            let coverage = singleShort ? "1" : words.map { _ in "(instr(e.terms,?)>0)" }.joined(separator: " + ")
            // SQLite otherwise sometimes scans all payload rows first and looks up
            // a posting for each, even for a rare one-character search.
            let entryJoin = singleShort ? "CROSS JOIN" : "JOIN"
            let matches = parts.count == 1 ? "SELECT rowid,relevance FROM postings"
                : "SELECT rowid,min(relevance) AS relevance FROM postings GROUP BY rowid"
            let ranking = "exact DESC,coverage DESC,prefix DESC,includes DESC,play_count DESC,relevance,title_key,id"
            // The public result already caps each kind independently. Keep that bound in
            // SQLite's sort, with lightweight keys, and load JSON only for selected rows.
            let perKind = ["artist", "album", "playlist", "song"].map { kind in
                "SELECT * FROM (SELECT * FROM candidates WHERE kind='\(kind)' ORDER BY \(ranking) LIMIT (SELECT count FROM result_limit))"
            }.joined(separator: " UNION ALL ")
            let sql = """
                WITH postings AS (\(parts.joined(separator: " UNION ALL "))),
                matches AS (\(matches)),
                candidates AS MATERIALIZED (
                    SELECT e.rowid,e.kind,e.id,e.title_key,(\(coverage)) AS coverage,m.relevance,
                        e.title_key=? AS exact,instr(e.title_key,?)=1 AS prefix,instr(e.title_key,?)>0 AS includes,
                        min(coalesce(json_extract(e.payload,'$.libraryPlayCount'),0),100) AS play_count
                    FROM matches m \(entryJoin) entries e ON e.rowid=m.rowid WHERE e.visible=1
                ), result_limit(count) AS (VALUES(?)),
                selected AS (\(perKind)), ordered AS (
                    SELECT rowid,row_number() OVER(PARTITION BY kind ORDER BY \(ranking)) AS position FROM selected
                )
                SELECT e.kind,e.id,e.payload,o.position
                FROM ordered o JOIN entries e ON e.rowid=o.rowid ORDER BY e.kind,o.position
                """
            let stmt = try statement(db, sql)
            defer { sqlite3_finalize(stmt) }
            var n: Int32 = 1
            if !longWords.isEmpty {
                let match = longWords.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
                    .joined(separator: " OR ")
                bind(match, to: stmt, at: n)
                n += 1
            }
            for word in shortWords {
                bind(word, to: stmt, at: n); n += 1
            }
            if !singleShort {
                for word in words { bind(word, to: stmt, at: n); n += 1 }
            }
            for _ in 0..<3 { bind(phrase, to: stmt, at: n); n += 1 }
            sqlite3_bind_int64(stmt, n, Int64(limit))
            var status = sqlite3_step(stmt)
            let decoder = JSONDecoder()
            while status == SQLITE_ROW {
                try Task.checkCancellation()
                let kind = string(stmt, 0), key = kind + ":" + string(stmt, 1)
                let data = Data(string(stmt, 2).utf8)
                hits.ftsRelevance[key] = spelling ? 0 : 1 / Double(sqlite3_column_int64(stmt, 3))
                switch kind {
                case "artist": hits.artists.append(try decoder.decode(LibraryIndexService.IndexedArtist.self, from: data))
                case "album": hits.albums.append(try decoder.decode(LibraryIndexService.IndexedAlbum.self, from: data))
                case "song": hits.songs.append(try decoder.decode(DisplayableSong.self, from: data))
                case "playlist": hits.playlists.append(try decoder.decode(LibraryIndexService.IndexedPlaylist.self, from: data))
                default: break
                }
                status = sqlite3_step(stmt)
            }
            guard status == SQLITE_DONE else { throw StoreError(message: String(cString: sqlite3_errmsg(db))) }
        }
        try collect(Array(terms.prefix(32)), spelling: false)
        let needsSpelling = hits.isEmpty && terms.count == 1
        if needsSpelling, let term = terms.first, term.count >= 4 {
            // Trigram fragments find candidates for the bounded edit-distance check.
            var fragments = Set<String>()
            for i in 0...term.count-3 { fragments.insert(String(term.dropFirst(i).prefix(3))) }
            try collect(Array(fragments.sorted().prefix(24)), spelling: true)
            func plausible(_ fields: String...) -> Bool {
                fields.contains { field in LibrarySearchRanking.words(field).contains { LibrarySearchRanking.near(term, $0) } }
            }
            hits.artists.removeAll { !plausible($0.name) }
            hits.albums.removeAll { !plausible($0.name, $0.artist ?? "") }
            hits.playlists.removeAll { !plausible($0.name) }
            hits.songs.removeAll { !plausible($0.title, $0.artist ?? "", $0.albumName ?? "") }
        }
        if let seed {
            func union<T>(_ direct: [T], _ native: [T], id: KeyPath<T, String>) -> [T] {
                var seen = Set(direct.map { $0[keyPath: id] })
                return direct + native.filter { seen.insert($0[keyPath: id]).inserted }
            }
            hits.artists = union(hits.artists, seed.artists, id: \.id)
            hits.albums = union(hits.albums, seed.albums, id: \.id)
            hits.playlists = union(hits.playlists, seed.playlists, id: \.id)
            hits.songs = union(hits.songs, seed.songs, id: \.id)
            hits.relatedIDs = seed.relatedIDs
            hits.suggestions = seed.suggestions
            hits.rankedIDs = seed.rankedIDs
        }
        if needsSpelling { succeeded = true; return hits }
        func directName(_ name: String) -> Bool {
            let indexed = HangulRomanization.searchTokens(name)
            return LibrarySearchRanking.words(query).allSatisfy { word in
                indexed.contains { $0.contains(word) || $0.contains(HangulRomanization.romanize(word)) }
            }
        }
        let artistIDs = hits.artists.filter { directName($0.name) }.map(\.id)
        let directAlbums = hits.albums.filter { directName($0.name) }.map(\.id)
        if artistIDs.isEmpty && directAlbums.isEmpty { succeeded = true; return hits }
        let directSongs = Set(hits.songs.filter { song in
            let title = song.title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            return tokens.contains(where: title.contains)
        }.map(\.id))
        let encoder = JSONEncoder()
        let ids = String(decoding: try encoder.encode(artistIDs), as: UTF8.self)
        let albumIDs = String(decoding: try encoder.encode(directAlbums), as: UTF8.self)
        let stmt = try statement(db, """
            WITH matched_artists(id) AS (SELECT value FROM json_each(?)),
            direct_albums(id) AS (SELECT value FROM json_each(?)),
            credited AS (
                SELECT kind,id FROM search_credit WHERE artist IN matched_artists
            ), owned(id) AS (
                SELECT id FROM credited WHERE kind='album'
            ), tracks(id) AS (
                SELECT id FROM credited WHERE kind='song' UNION
                SELECT id FROM entries WHERE kind='song' AND json_extract(payload,'$.albumId') IN
                    (SELECT id FROM owned UNION SELECT id FROM direct_albums)
            ), releases(id) AS (
                SELECT id FROM owned UNION SELECT json_extract(payload,'$.albumId') FROM entries
                    WHERE kind='song' AND id IN (SELECT id FROM credited WHERE kind='song')
            ), selected(kind,id) AS (
                SELECT 'album',id FROM releases UNION ALL SELECT 'song',id FROM tracks
            )
            SELECT e.kind,e.payload FROM selected JOIN entries e USING(kind,id)
            WHERE e.visible=1 ORDER BY e.kind,e.ordinal,e.id
            """)
        defer { sqlite3_finalize(stmt) }
        bind(ids, to: stmt, at: 1); bind(albumIDs, to: stmt, at: 2)
        var albumsSeen = Set(hits.albums.map(\.id)), songsSeen = Set(hits.songs.map(\.id))
        var status = sqlite3_step(stmt)
        while status == SQLITE_ROW {
            try Task.checkCancellation()
            let payload = Data(string(stmt, 1).utf8)
            if string(stmt, 0) == "album" {
                let album = try JSONDecoder().decode(LibraryIndexService.IndexedAlbum.self, from: payload)
                if hits.albums.count < limit, albumsSeen.insert(album.id).inserted { hits.albums.append(album) }
                if albumsSeen.contains(album.id), !directAlbums.contains(album.id) { hits.relatedIDs.insert("album:" + album.id) }
            } else if string(stmt, 0) == "song" {
                let song = try JSONDecoder().decode(DisplayableSong.self, from: payload)
                if hits.songs.count < limit, songsSeen.insert(song.id).inserted { hits.songs.append(song) }
                if songsSeen.contains(song.id), !directSongs.contains(song.id) { hits.relatedIDs.insert("song:" + song.id) }
            }
            status = sqlite3_step(stmt)
        }
        guard status == SQLITE_DONE else { throw StoreError(message: String(cString: sqlite3_errmsg(db))) }
        succeeded = true
        return hits
    }
}
