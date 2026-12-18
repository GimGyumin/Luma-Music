// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import OSLog
import SwiftSonic

/// Lightweight local catalog index for faster search + AI context.
/// Persists songs, artists, albums and playlists per server; search never needs a catalog request.
@MainActor
@Observable
final class LibraryIndexService {
    // The index state below is written only by LibraryIndexService+Rebuild.swift; views read it.
    // Swift cannot limit a setter to a type plus its extensions in other files, hence no `private(set)`.
    var isIndexing = false

    var lastIndexedAt: Date?

    var entryCount = 0

    var progress: Double = 0

    var isPreparing = false

    var lastError: UserFacingError?

    var lastBuildSucceeded = false

    var hasUsableIndex: Bool { lastIndexedAt != nil && loadedServerID == serverID() && installedRevision == accountRevision() }

    var artists: [IndexedArtist] = []

    var albums: [IndexedAlbum] = []

    var playlists: [IndexedPlaylist] = []

    var songs: [DisplayableSong] = []

    func replaySongs(for id: UUID) -> [String: DisplayableSong] {
        hasUsableIndex && loadedServerID == id ? variants.songsByID : [:]
    }

    var variants = AtmosVariantCatalogue()

    struct DetailVariantCatalog {
        let catalog: AtmosVariantCatalogue
    }

    var detailVariants: [String: DetailVariantCatalog] = [:]

    var detailServerID: UUID?

    @ObservationIgnored let defaults: UserDefaults

    var atmosSelectionRevision = 0

    var atmosSelectionRevisionToken: Int { _ = atmosSelectionRevision; return atmosSelectionRevision }

    var songTokens: [[String]] = []

    var artistTokens: [[String]] = []

    var albumTokens: [[String]] = []

    var playlistTokens: [[String]] = []

    struct QueryCacheKey: Hashable {
        let query: String
        let limit: Int
        let generation: UInt64
        let revision: UInt64
        let server: UUID?
        let snapshot: Date?
    }

    var queryCache = ExpiringBoundedCache<QueryCacheKey, LocalHits>(countLimit: 24, costLimit: 12_000, lifetime: 45)

    var generation: UInt64 = 0

    var loadedServerID: UUID?

    let serverID: @MainActor () -> UUID?

    let networkAvailable: @MainActor () -> Bool

    let directory: URL?

    let accountRevision: @MainActor () -> UInt64

    let cacheScope: @MainActor () -> String?

    var installedRevision: UInt64?

    init(serverID: @escaping @MainActor () -> UUID? = { nil }, networkAvailable: @escaping @MainActor () -> Bool = { true }, directory: URL? = nil, defaults: UserDefaults = .standard, accountRevision: @escaping @MainActor () -> UInt64 = { 0 }, cacheScope: @escaping @MainActor () -> String? = { nil }) {
        self.serverID = serverID
        self.networkAvailable = networkAvailable
        self.directory = directory
        self.defaults = defaults
        self.accountRevision = accountRevision
        self.cacheScope = cacheScope
    }

    static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("app.luma/library-index", isDirectory: true)
    }

    nonisolated struct Snapshot: Codable, Sendable {
        var artists: [IndexedArtist]
        var albums: [IndexedAlbum]
        var playlists: [IndexedPlaylist]
        var songs: [DisplayableSong]
        var date: Date
        var albumCatalog: [AlbumID3]? = nil
        var atmosMatches: [String: String]? = nil
        var atmosMatchingVersion: Int? = nil
    }

    @ObservationIgnored var onSnapshot: (@MainActor (Snapshot, UUID) -> Void)?

    @ObservationIgnored var installedSnapshot: Snapshot?

    var searchableSnapshot: Snapshot? {
        guard loadedServerID == serverID(), installedRevision == accountRevision() else { return nil }
        return installedSnapshot
    }

    var playlistRefreshTask: Task<Void, Never>?

    var indexTask: Task<Void, Never>?

    var indexTaskServerID: UUID?

    var indexTaskRevision: UInt64?

    var persistedIndexDate: Date?

    var catalogURL: URL? {
        serverID().flatMap { id in
            let suffix = cacheScope().map { "-" + $0 } ?? ""
            return directory?.appendingPathComponent("\(id)\(suffix).sqlite")
        }
    }

    nonisolated struct IndexedArtist: Sendable, Codable {
        let id: String
        let name: String
        let coverArtId: String?
    }

    nonisolated struct IndexedAlbum: Sendable, Codable {
        let id: String
        let name: String
        let artist: String?
        let artistId: String?
        let albumArtistIDs: [String]
        let relatedArtistIDs: [String]
        let relatedArtistNames: [String]
        let coverArtId: String?

        init(id: String, name: String, artist: String?, artistId: String? = nil, albumArtistIDs: [String] = [],
             relatedArtistIDs: [String] = [], relatedArtistNames: [String] = [], coverArtId: String?) {
            self.id = id
            self.name = name
            self.artist = artist
            self.artistId = artistId
            self.albumArtistIDs = albumArtistIDs
            self.relatedArtistIDs = relatedArtistIDs
            self.relatedArtistNames = relatedArtistNames
            self.coverArtId = coverArtId
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            id = try values.decode(String.self, forKey: .id)
            name = try values.decode(String.self, forKey: .name)
            artist = try values.decodeIfPresent(String.self, forKey: .artist)
            artistId = try values.decodeIfPresent(String.self, forKey: .artistId)
            albumArtistIDs = try values.decodeIfPresent([String].self, forKey: .albumArtistIDs) ?? []
            relatedArtistIDs = try values.decodeIfPresent([String].self, forKey: .relatedArtistIDs) ?? []
            relatedArtistNames = try values.decodeIfPresent([String].self, forKey: .relatedArtistNames) ?? []
            coverArtId = try values.decodeIfPresent(String.self, forKey: .coverArtId)
        }
    }

    nonisolated struct IndexedPlaylist: Sendable, Codable {
        let id: String
        let name: String
        let coverArtId: String?
        var summary: String? = nil
        var trackCount: Int? = nil
        var owner: String? = nil
    }

    nonisolated struct LocalHits: Sendable {
        var artists: [IndexedArtist]
        var albums: [IndexedAlbum]
        var playlists: [IndexedPlaylist]
        var songs: [DisplayableSong] = []
        var relatedIDs: Set<String> = []
        var rankedIDs: [String] = []
        var suggestions: [String] = []
        var ftsRelevance: [String: Double] = [:]
        var isEmpty: Bool { artists.isEmpty && albums.isEmpty && playlists.isEmpty && songs.isEmpty }
    }

    nonisolated struct ArtistPageLibrary: Sendable {
        let albums: [AlbumID3]
        let tracks: [DisplayableSong]
        let featuring: [DisplayableSong]

        static func isGuest(_ song: DisplayableSong, artistID: String, ownedAlbums: Set<String>) -> Bool {
            guard song.contributingArtists?.contains(where: { $0.id == artistID }) == true,
                  song.artistId != artistID,
                  song.albumArtists?.contains(where: { $0.id == artistID }) != true,
                  song.albumId.map(ownedAlbums.contains) != true else { return false }
            // Require a different lead track or album artist from the server's credit data.
            return song.artistId?.isEmpty == false
                || song.albumArtists?.contains(where: { !$0.id.isEmpty }) == true
        }
    }
}

// MARK: - Library index schema version

/// Tracks whether the in-memory library index has been built for the current schema
/// version. Users who upgraded from a build that predates library indexing start with an
/// empty index, so RootView routes them to the "Preparing Luma" screen once to index
/// their catalog before Home appears.
enum LibraryIndexSchema {
    static let versionKey = "luma.libraryIndex.schemaVersion"
    /// Bump when the index contents change shape so existing installs re-index once.
    static let currentVersion = 2

    static var needsPreparation: Bool {
        UserDefaults.standard.integer(forKey: versionKey) < currentVersion
    }

    static func markPrepared() {
        UserDefaults.standard.set(currentVersion, forKey: versionKey)
    }
}
