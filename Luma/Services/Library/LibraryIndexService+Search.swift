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
    func search(query: String, limit: Int = 20) -> LocalHits {
        guard hasUsableIndex else { return LocalHits(artists: [], albums: [], playlists: []) }
        if persistedIndexDate == lastIndexedAt, let url = catalogURL,
           let hits = try? LibraryCatalogStore.search(query, limit: limit, at: url) {
            return Self.addingTranslatedTitles(to: hits, query: query, limit: limit, artists: artists, albums: albums, songs: songs)
        }
        let hits = Self.match(query: query, limit: limit, artists: artists, albums: albums,
                   playlists: playlists, songs: songs, artistTokens: artistTokens,
                   albumTokens: albumTokens, playlistTokens: playlistTokens, songTokens: songTokens)
        return Self.addingTranslatedTitles(to: hits, query: query, limit: limit, artists: artists, albums: albums, songs: songs)
    }

    nonisolated static func addingTranslatedTitles(
        to hits: LocalHits, query: String, limit: Int, artists: [IndexedArtist], albums: [IndexedAlbum],
        songs: [DisplayableSong]
    ) -> LocalHits {
        let matches = LocalizedTitleIndex.matching(query)
        var result = hits
        let names = matches.artists
        if !names.isEmpty {
            let present = Set(result.artists.map(\.id))
            result.artists += artists.lazy.filter { names.contains($0.name) && !present.contains($0.id) }.prefix(limit)
        }
        if !matches.songs.isEmpty || !names.isEmpty {
            let present = Set(result.songs.map(\.id))
            result.songs += songs.lazy.filter {
                (matches.songs.contains($0.id) || $0.artist.map(names.contains) == true) && !present.contains($0.id)
            }.prefix(limit)
        }
        if !matches.albums.isEmpty || !names.isEmpty {
            let present = Set(result.albums.map(\.id))
            result.albums += albums.lazy.filter {
                (matches.albums.contains($0.id) || $0.artist.map(names.contains) == true) && !present.contains($0.id)
            }.prefix(limit)
        }
        return result
    }

    func artistPageLibrary(artistID: String, albumTitleKeys: Set<String>) async -> ArtistPageLibrary? {
        guard hasUsableIndex, let snapshot = searchableSnapshot else { return nil }
        let revision = accountRevision()
        let token = generation
        let store = persistedIndexDate == snapshot.date ? catalogURL : nil
        let worker = Task.detached(priority: .utility) {
            let owned = Set(snapshot.albums.filter {
                $0.artistId == artistID || $0.albumArtistIDs.contains(artistID)
            }.map(\.id))
            let related: [DisplayableSong]
            if let store, let indexed = try? LibraryCatalogStore.songs(creditedTo: artistID, at: store) {
                related = indexed
            } else {
                related = snapshot.songs.filter {
                    !Task.isCancelled && ($0.artistId == artistID || $0.albumId.map(owned.contains) == true
                        || $0.contributingArtists?.contains(where: { $0.id == artistID }) == true
                        || $0.albumArtists?.contains(where: { $0.id == artistID }) == true)
                }
            }
            let catalog = snapshot.albumCatalog ?? snapshot.albums.map {
                AlbumID3(id: $0.id, name: $0.name, songCount: 0, duration: 0,
                         artist: $0.artist, artistId: $0.artistId, coverArt: $0.coverArtId)
            }
            let candidates = catalog.filter {
                !Task.isCancelled && albumTitleKeys.contains(AppleAlbumMatch.titleWithoutMasteringLabel($0.name))
            }
            let featuring = related.filter { ArtistPageLibrary.isGuest($0, artistID: artistID, ownedAlbums: owned) }
            return ArtistPageLibrary(albums: candidates, tracks: related, featuring: featuring)
        }
        let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
        guard token == generation, revision == accountRevision(), snapshot.date == lastIndexedAt,
              hasUsableIndex, !Task.isCancelled else { return nil }
        return result
    }

    func searchInBackground(query: String, limit: Int = 80, seed: LocalHits? = nil) async -> LocalHits {
        guard !Task.isCancelled, hasUsableIndex else { return seed ?? LocalHits(artists: [], albums: [], playlists: []) }
        let revision = accountRevision()
        let token = generation
        let cacheKey = QueryCacheKey(query: query, limit: limit, generation: token, revision: revision,
                                     server: serverID(), snapshot: lastIndexedAt)
        if seed == nil, let hit = queryCache.value(forKey: cacheKey) { return hit }
        let indexedEntryCount = entryCount
        let store = persistedIndexDate == lastIndexedAt ? catalogURL : nil
        let worker = Task.detached(priority: .userInitiated) {
            [artists, albums, playlists, songs, artistTokens, albumTokens, playlistTokens, songTokens] in
            if let store, let hits = try? LibraryCatalogStore.search(query, limit: limit, at: store, seed: seed) { return hits }
            let startedAt = ProcessInfo.processInfo.systemUptime
            let hits = Self.match(query: query, limit: limit, artists: artists, albums: albums,
                                  playlists: playlists, songs: songs, artistTokens: artistTokens,
                                  albumTokens: albumTokens, playlistTokens: playlistTokens, songTokens: songTokens, seed: seed)
            let elapsedMilliseconds = Int((ProcessInfo.processInfo.systemUptime - startedAt) * 1_000)
            Logger.library.debug("Local search took \(elapsedMilliseconds) ms for \(indexedEntryCount) entries (limit \(limit))")
            return hits
        }
        let indexed = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
        let result = Self.addingTranslatedTitles(to: indexed, query: query, limit: limit, artists: artists,
                                                albums: albums, songs: songs)
        guard token == generation, revision == accountRevision(), hasUsableIndex, !Task.isCancelled else {
            return LocalHits(artists: [], albums: [], playlists: [])
        }
        if seed == nil {
            queryCache.insert(result, forKey: cacheKey, cost: max(1, result.songs.count + result.albums.count
                + result.artists.count + result.playlists.count))
        }
        return result
    }

    nonisolated static func match(
        query: String, limit: Int, artists: [IndexedArtist], albums: [IndexedAlbum],
        playlists: [IndexedPlaylist], songs: [DisplayableSong], artistTokens: [[String]],
        albumTokens: [[String]], playlistTokens: [[String]], songTokens: [[String]], seed: LocalHits? = nil
    ) -> LocalHits {
        let queryTokens = HangulRomanization.searchTokens(query)
        guard !queryTokens.isEmpty else {
            return LocalHits(artists: [], albums: [], playlists: [])
        }

        func matches(_ tokens: [String]) -> Bool {
            queryTokens.contains { query in tokens.contains { $0.contains(query) } }
        }
        func collect<T>(_ values: [T], tokens: [[String]], title: KeyPath<T, String>) -> [T] {
            guard limit > 0 else { return [] }
            let phrase = LibrarySearchRanking.words(query).joined(separator: " ")
            var best: [T] = [], other: [T] = []
            for (value, terms) in zip(values, tokens) {
                if Task.isCancelled { break }
                guard matches(terms) else { continue }
                if LibrarySearchRanking.words(value[keyPath: title]).joined(separator: " ") == phrase {
                    if best.count < limit { best.append(value) }
                } else if other.count < limit { other.append(value) }
            }
            return Array((best + other).prefix(limit))
        }
        var hits = LocalHits(artists: collect(artists, tokens: artistTokens, title: \.name),
                             albums: collect(albums, tokens: albumTokens, title: \.name),
                             playlists: collect(playlists, tokens: playlistTokens, title: \.name),
                             songs: collect(songs, tokens: songTokens, title: \.title))
        if let seed {
            func append<T>(_ values: inout [T], _ extra: [T], id: KeyPath<T, String>) {
                var seen = Set(values.map { $0[keyPath: id] })
                values += extra.filter { seen.insert($0[keyPath: id]).inserted }
            }
            append(&hits.artists, seed.artists, id: \.id)
            append(&hits.albums, seed.albums, id: \.id)
            append(&hits.playlists, seed.playlists, id: \.id)
            append(&hits.songs, seed.songs, id: \.id)
            hits.rankedIDs = seed.rankedIDs
            hits.relatedIDs = seed.relatedIDs
            hits.suggestions = seed.suggestions
        }
        let artistIDs = Set(hits.artists.filter { artist in
            LibrarySearchRanking.words(query).allSatisfy { word in
                HangulRomanization.searchTokens(artist.name).contains { $0.contains(word) || $0.contains(HangulRomanization.romanize(word)) }
            }
        }.map(\.id))
        let directAlbums = Set(hits.albums.filter { album in
            LibrarySearchRanking.words(query).allSatisfy { album.name.localizedStandardContains($0) }
        }.map(\.id))
        let ownedAlbums = Set(albums.filter { $0.artistId.map(artistIDs.contains) == true || $0.albumArtistIDs.contains(where: artistIDs.contains) }.map(\.id))
        var relatedAlbums = ownedAlbums
        var seenSongs = Set(hits.songs.map(\.id))
        for song in songs {
            if Task.isCancelled { break }
            let contributors = (song.contributingArtists ?? []) + (song.albumArtists ?? [])
            let artistMatch = song.artistId.map(artistIDs.contains) == true
                || contributors.contains { artistIDs.contains($0.id) }
            if artistMatch, let albumID = song.albumId { relatedAlbums.insert(albumID) }
            guard artistMatch || song.albumId.map({ ownedAlbums.contains($0) || directAlbums.contains($0) }) == true else { continue }
            if hits.songs.count < limit, seenSongs.insert(song.id).inserted { hits.songs.append(song) }
            if seenSongs.contains(song.id), !queryTokens.contains(where: { song.title.localizedStandardContains($0) }) {
                hits.relatedIDs.insert("song:" + song.id)
            }
        }
        var seenAlbums = Set(hits.albums.map(\.id))
        for album in albums where relatedAlbums.contains(album.id) {
            if Task.isCancelled { break }
            if hits.albums.count < limit, seenAlbums.insert(album.id).inserted { hits.albums.append(album) }
            if seenAlbums.contains(album.id), !directAlbums.contains(album.id) { hits.relatedIDs.insert("album:" + album.id) }
        }
        return hits
    }
}
