// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import SwiftData

actor SearchDownloadStore {
    private let modelContainer: ModelContainer
    private var recentSignals: (server: UUID, until: Date, values: [String: LibrarySearchRanking.Signals])?

    init(modelContainer: ModelContainer) { self.modelContainer = modelContainer }

    // A single matching word is enough for retrieval. The ranker checks the full
    // query across fields. Fetch only matching snapshots from this server.
    func matching(_ query: String, serverId: UUID) -> [DisplayableSong] {
        let songs = candidates(query, serverId: serverId)
        let rows = SearchResultItem.ranked(songs.map(SearchResultItem.song), query: query, locale: .current)
        return rows.compactMap { if case .song(let song) = $0 { return song }; return nil }
    }

    func downloadedSongs(serverId: UUID) -> [DisplayableSong] {
        let context = ModelContext(modelContainer)
        let descriptor = FetchDescriptor<DownloadedTrack>(
            predicate: #Predicate { $0.serverId == serverId },
            sortBy: [SortDescriptor(\.title)]
        )
        return ((try? context.fetch(descriptor)) ?? []).map { DisplayableSong(from: $0) }
    }

    private func candidates(_ query: String, serverId: UUID) -> [DisplayableSong] {
        guard !Task.isCancelled, let word = LibrarySearchRanking.words(query).first else { return [] }
        let term = word.count >= 4 ? String(word.prefix(word.count / 2)) : word
        let other = word.count >= 4 ? String(word.suffix(word.count / 2)) : term
        let context = ModelContext(modelContainer)
        func fetch(containing fragment: String) -> [DownloadedTrack] {
            let descriptor = FetchDescriptor<DownloadedTrack>(predicate: #Predicate { track in
                track.serverId == serverId && (track.title.localizedStandardContains(fragment)
                    || track.artist?.localizedStandardContains(fragment) == true
                    || track.album?.localizedStandardContains(fragment) == true)
            })
            return (try? context.fetch(descriptor)) ?? []
        }
        let leading = fetch(containing: term)
        let trailing = other == term ? [] : fetch(containing: other)
        var ids = Set<String>()
        return (leading + trailing).filter { ids.insert($0.songId).inserted }.map { DisplayableSong(from: $0) }

    }

    func collections(_ query: String, serverId: UUID) -> LibraryIndexService.LocalHits {
        let songs = matching(query, serverId: serverId)
        var artists = [String: LibraryIndexService.IndexedArtist]()
        var albums = [String: LibraryIndexService.IndexedAlbum]()
        for song in songs {
            if let id = song.artistId, let name = song.artist {
                artists[id] = .init(id: id, name: name, coverArtId: nil)
            }
            if let id = song.albumId, let name = song.albumName {
                albums[id] = .init(id: id, name: name, artist: song.artist, coverArtId: song.coverArtId)
            }
        }
        let context = ModelContext(modelContainer)
        let descriptor = FetchDescriptor<DownloadedPlaylist>(predicate: #Predicate { $0.serverId == serverId && $0.tracksCount > 0 })
        let playlists = ((try? context.fetch(descriptor)) ?? []).map {
            LibraryIndexService.IndexedPlaylist(id: $0.playlistId, name: $0.name, coverArtId: $0.coverArtId)
        }
        return .init(artists: Array(artists.values), albums: Array(albums.values), playlists: playlists, songs: songs)
    }

    func signals(serverId: UUID) -> [String: LibrarySearchRanking.Signals] {
        if let cache = recentSignals, cache.server == serverId, cache.until > .now { return cache.values }
        let context = ModelContext(modelContainer)
        let account = serverId.uuidString
        var descriptor = FetchDescriptor<PlaybackEvent>(predicate: #Predicate { $0.serverId == account },
                                                       sortBy: [SortDescriptor(\.timestamp, order: .reverse)])
        descriptor.fetchLimit = 2000
        var result: [String: LibrarySearchRanking.Signals] = [:]
        for play in (try? context.fetch(descriptor)) ?? [] {
            let keys = ["song:" + play.trackId, play.albumId.map { "album:" + $0 }, play.artistId.map { "artist:" + $0 }]
            for key in keys.compactMap({ $0 }) {
                result[key, default: .init()].plays += 1
                if result[key]?.lastPlayed == nil { result[key]?.lastPlayed = play.timestamp }
            }
        }
        let favorites = FetchDescriptor<FavoriteRecord>(predicate: #Predicate { $0.serverId == serverId })
        for favorite in (try? context.fetch(favorites)) ?? [] {
            result[favorite.itemType + ":" + favorite.itemId, default: .init()].favorite = true
        }
        recentSignals = (serverId, Date.now.addingTimeInterval(30), result)
        return result
    }
}
