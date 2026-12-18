// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import OSLog
import SwiftSonic

/// Addresses the watch can stream by itself, one per song asked for.
nonisolated struct WatchStreamAddresses: Sendable {
    var signed: WatchStreamSigner.Addresses
    var headers: [String: String]
    var library: String? = nil
}

/// Answers the watch app's requests with the iPhone's player and library. It keeps no playback
/// state of its own; `PlayerService` stays the single source of truth.
actor WatchRemoteHandler {
    /// How many recently added albums the watch lists.
    static let recentAlbumCount = 50
    /// Albums in the Home and Suggestions grids.
    static let gridAlbumCount = 20
    /// Songs added by "play similar".
    static let similarCount = 30
    static let topSongCount = 25
    static let similarArtistCount = 10

    private let player: any PlayerServiceProtocol
    private let playerState: PlayerState
    private let serverState: ServerState
    private let library: any LibraryServiceProtocol
    private let favorites: any FavoritesServiceProtocol
    private let radio: any RadioServiceProtocol
    private let output: @MainActor () -> WatchOutput?
    private let coverID: @MainActor (DisplayableSong) -> String?
    private let artwork: @MainActor (String, Int) async -> Data?
    private let addresses: @Sendable ([DisplayableSong], WatchStreamSigner.Options) async throws -> WatchStreamAddresses
    private let account: @Sendable () async throws -> WatchReply
    private let addToPlaylist: @Sendable (_ playlistID: String, WatchSubject) async throws -> Void
    private let shareLink: @Sendable (WatchSubject) async throws -> URL
    private let waitUntilReady: @Sendable () async -> Void

    init(
        player: any PlayerServiceProtocol,
        playerState: PlayerState,
        serverState: ServerState,
        library: any LibraryServiceProtocol,
        favorites: any FavoritesServiceProtocol,
        radio: any RadioServiceProtocol,
        output: @escaping @MainActor () -> WatchOutput?,
        coverID: @escaping @MainActor (DisplayableSong) -> String?,
        artwork: @escaping @MainActor (String, Int) async -> Data?,
        addresses: @escaping @Sendable ([DisplayableSong], WatchStreamSigner.Options) async throws -> WatchStreamAddresses,
        account: @escaping @Sendable () async throws -> WatchReply,
        addToPlaylist: @escaping @Sendable (_ playlistID: String, WatchSubject) async throws -> Void,
        shareLink: @escaping @Sendable (WatchSubject) async throws -> URL,
        waitUntilReady: @escaping @Sendable () async -> Void
    ) {
        self.player = player
        self.playerState = playerState
        self.serverState = serverState
        self.library = library
        self.favorites = favorites
        self.radio = radio
        self.output = output
        self.coverID = coverID
        self.artwork = artwork
        self.addresses = addresses
        self.account = account
        self.addToPlaylist = addToPlaylist
        self.shareLink = shareLink
        self.waitUntilReady = waitUntilReady
    }

    // MARK: - State

    @MainActor
    func state(at date: Date = Date()) -> WatchState {
        // A live station replaces the current track rather than filling it.
        if let station = playerState.currentRadio {
            return WatchState(nowPlaying: nowPlaying(station: station, at: date), sentAt: date)
        }
        guard let song = playerState.currentTrack else {
            return WatchState(nowPlaying: nil, sentAt: date)
        }
        let playback = playerState.playbackState
        return WatchState(
            nowPlaying: WatchNowPlaying(
                trackID: song.id,
                title: song.title,
                artist: song.artist,
                album: song.albumName,
                artworkID: coverID(song),
                isPlaying: playback.hasPlaybackIntent,
                isLoading: playback.isAwaitingAudio,
                position: playerState.pendingSeekPosition ?? playerState.position,
                duration: playerState.duration > 0 ? playerState.duration : song.duration,
                sampledAt: date,
                isFavorite: favorites.isFavorite(itemType: .song, itemId: song.id),
                isShuffled: playerState.isShuffled,
                repeatMode: playerState.repeatMode,
                isLiveStream: playerState.isLiveStream,
                queueRevision: playerState.queueRevision,
                output: output(),
                artistID: song.artistId,
                albumID: song.albumId
            ),
            sentAt: date
        )
    }

    @MainActor
    private func nowPlaying(station: InternetRadioStation, at date: Date) -> WatchNowPlaying {
        WatchNowPlaying(
            trackID: "radio:\(station.id)",
            title: station.name,
            artworkID: station.coverArt,
            isPlaying: playerState.playbackState.hasPlaybackIntent,
            isLoading: playerState.playbackState.isAwaitingAudio,
            position: 0,
            duration: 0,
            sampledAt: date,
            isFavorite: false,
            isShuffled: false,
            repeatMode: .off,
            isLiveStream: true,
            queueRevision: playerState.queueRevision,
            output: output()
        )
    }

    // MARK: - Requests

    func reply(to request: WatchRequest) async -> WatchReply {
        await waitUntilReady()
        // A widget or watch tap can launch the app before the saved account is loaded.
        if let failure = await accountFailure() { return .failure(failure) }
        do {
            switch request {
            case .state:
                await restoreSessionIfIdle()
                return .state(await state())
            case .transport(let command):
                try await perform(command)
                return .state(await state())
            case .setFavorite(let trackID, let isFavorite):
                try await setFavorite(trackID: trackID, isFavorite)
                return .state(await state())
            case .queue(let offset):
                return .tracks(await queuePage(offset: offset))
            case .playQueueItem(let index, let trackID):
                try await playQueueItem(at: index, trackID: trackID)
                return .state(await state())
            case .browse(let source, let offset):
                return .items(.slice(try await items(in: source), offset: offset))
            case .tracks(let collection, let offset):
                let songs = try await songs(in: collection)
                let tracks = await MainActor.run {
                    songs.enumerated().map { index, song in
                        var track = Self.track(song, index: index)
                        track.artworkID = coverID(song)
                        return track
                    }
                }
                return .tracks(.slice(tracks, offset: offset))
            case .play(let collection, let startIndex, let trackID, let shuffled):
                try await play(collection, startIndex: startIndex, trackID: trackID, shuffled: shuffled)
                return .state(await state())
            case .playStation(let id):
                guard let station = try await radio.listStations(forceRefresh: false).first(where: { $0.id == id }) else {
                    throw WatchFailure.notFound
                }
                try await player.playRadio(station)
                // An unsupported format is refused without an error, with its notice on the iPhone only.
                guard await MainActor.run(body: { playerState.currentRadio?.id == id }) else {
                    throw WatchFailure.unavailable
                }
                return .state(await state())
            case .artwork(let id, let pixels):
                guard let data = await artwork(id, pixels), data.count <= WatchLink.maximumArtworkBytes else {
                    return .failure(.notFound)
                }
                return .artwork(data)
            case .streams(let source, let offset, let lowBandwidth):
                return .streams(try await streamPage(source, offset: offset,
                                                     options: .init(lowBandwidth: lowBandwidth)))
            case .download(let collection, let offset):
                return .streams(try await streamPage(.collection(collection, shuffleSeed: nil), offset: offset,
                                                     options: .init(forDownload: true)))
            case .account:
                return try await account()
            case .takeBack(let source, let index, let trackID, let position):
                try await takeBack(source, index: index, trackID: trackID, position: position)
                return .state(await state())
            case .addToPlaylist(let id, let subject):
                try await addToPlaylist(id, subject)
                return .done
            case .shareLink(let subject):
                return .link(try await shareLink(subject))
            case .album(let id):
                return .album(try await albumPage(id: id))
            case .artist(let id):
                return .artist(try await artistPage(id: id))
            case .star(let subject, let isFavorite):
                try await star(subject, isFavorite)
                return .done
            case .enqueue(let collection, let next):
                let songs = try await songs(in: collection)
                guard !songs.isEmpty else { throw WatchFailure.notFound }
                await restoreSessionIfIdle()
                if next { await player.playNext(songs) } else { await player.addToQueue(songs) }
                return .state(await state())
            }
        } catch let failure as WatchFailure {
            return .failure(failure)
        } catch {
            Logger.watch.error("[WATCH] request failed: \(error.logSummary, privacy: .public)")
            return .failure(.unavailable)
        }
    }

    /// Nil once a server account is loaded.
    private func accountFailure() async -> WatchFailure? {
        await MainActor.run {
            guard serverState.activeServer == nil else { return nil }
            return serverState.isLoadingPersistedState ? .notReady : .signedOut
        }
    }

    // MARK: - Transport

    /// Brings back the last session after a background launch. A no-op while a song is loaded.
    private func restoreSessionIfIdle() async {
        let isIdle = await MainActor.run {
            playerState.currentTrack == nil && playerState.queue.isEmpty && playerState.currentRadio == nil
        }
        if isIdle {
            await player.restoreSession()
        }
    }

    private func perform(_ command: WatchTransportCommand) async throws {
        if command != .playSmartShuffle { await restoreSessionIfIdle() }
        switch command {
        case .play: await player.resume()
        case .pause: await player.pause()
        case .toggleShuffle: await player.toggleShuffle()
        case .cycleRepeat:
            let mode = await MainActor.run { playerState.repeatMode }
            await player.setRepeatMode(mode.next)
        case .playSmartShuffle: try await player.playSmartShuffle()
        case .playSimilar: try await playSimilar()
        }
    }

    private func playSimilar() async throws {
        guard let current = await MainActor.run(body: { playerState.currentTrack }) else {
            throw WatchFailure.noSimilar
        }
        let similar = try await library.similarBackfillQueue(targetSize: Self.similarCount, excludedIds: [current.id])
        guard !similar.isEmpty else { throw WatchFailure.noSimilar }
        await player.playNext(similar)
    }

    private func setFavorite(trackID: String, _ isFavorite: Bool) async throws {
        // The song may have changed between the tap and its delivery.
        guard await MainActor.run(body: { playerState.currentTrack?.id == trackID }) else {
            throw WatchFailure.notFound
        }
        if isFavorite {
            try await favorites.star(itemType: .song, itemId: trackID)
        } else {
            try await favorites.unstar(itemType: .song, itemId: trackID)
        }
    }

    private func star(_ subject: WatchSubject, _ isFavorite: Bool) async throws {
        let (type, id): (FavoriteType, String) = switch subject {
        case .song(let id): (.song, id)
        case .album(let id): (.album, id)
        case .artist(let id): (.artist, id)
        }
        if isFavorite {
            try await favorites.star(itemType: type, itemId: id)
        } else {
            try await favorites.unstar(itemType: type, itemId: id)
        }
    }

    // MARK: - Queue

    private func queuePage(offset: Int) async -> WatchPage<WatchTrack> {
        let (queue, currentIndex) = await MainActor.run { (playerState.queue, playerState.currentIndex) }
        let first = min(max(0, currentIndex), queue.count)
        let start = min(first + max(0, offset), queue.count)
        let end = min(start + WatchLink.pageSize, queue.count)
        // Rows carry their absolute queue index; offsets count from the playing row.
        let rows = (start..<end).map { Self.track(queue[$0], index: $0) }
        return WatchPage(elements: rows, nextOffset: end < queue.count ? end - first : nil)
    }

    private func playQueueItem(at index: Int, trackID: String) async throws {
        let queue = await MainActor.run { playerState.queue }
        guard queue.indices.contains(index), queue[index].id == trackID else { throw WatchFailure.notFound }
        try await player.play(tracks: queue, startIndex: index)
    }

    // MARK: - Playback on the watch

    private func streamPage(_ source: WatchStreamSource, offset: Int,
                            options: WatchStreamSigner.Options) async throws -> WatchStreamPage {
        let offset = max(0, offset)
        let songs: [DisplayableSong]
        let firstRow: Int
        var position: TimeInterval = 0
        switch source {
        case .queue:
            await restoreSessionIfIdle()
            let queue: [DisplayableSong]
            let currentIndex: Int
            (queue, currentIndex, position) = await MainActor.run {
                (playerState.queue, playerState.currentIndex,
                 offset == 0 ? playerState.pendingSeekPosition ?? playerState.position : 0)
            }
            songs = queue
            firstRow = min(max(0, currentIndex), queue.count) + offset
        case .collection(let collection, let shuffleSeed):
            songs = try await ordered(collection, shuffleSeed: shuffleSeed)
            firstRow = offset
        }
        let start = min(firstRow, songs.count)
        let end = min(start + WatchLink.streamPageSize, songs.count)
        let page = Array(songs[start..<end])
        guard !page.isEmpty else { throw WatchFailure.notFound }
        var options = options
        options.position = position
        let answer = try await addresses(page, options)
        guard answer.signed.addresses.count == page.count else { throw WatchFailure.unavailable }
        let streams = await MainActor.run {
            zip(page, answer.signed.addresses).enumerated().map { row, pair in
                let (song, address) = pair
                return WatchStream(track: Self.track(song, index: start + row), album: song.albumName,
                                   artworkID: coverID(song), url: address.url,
                                   fileExtension: address.fileExtension, fallbackURL: address.fallbackURL,
                                   artistID: song.artistId, albumID: song.albumId)
            }
        }
        return WatchStreamPage(
            streams: streams, headers: answer.headers,
            nextOffset: end < songs.count ? offset + page.count : nil,
            position: position, skippedByServer: answer.signed.skippedByServer,
            repeatMode: await MainActor.run { playerState.repeatMode },
            library: answer.library
        )
    }

    /// Continues on the iPhone from the song and time the watch had reached.
    private func takeBack(_ source: WatchStreamSource, index: Int, trackID: String,
                          position: TimeInterval) async throws {
        let songs: [DisplayableSong]
        var currentRow: Int?
        switch source {
        case .queue:
            await restoreSessionIfIdle()
            let (queue, currentIndex) = await MainActor.run { (playerState.queue, playerState.currentIndex) }
            songs = queue
            currentRow = currentIndex
        case .collection(let collection, let shuffleSeed):
            songs = try await ordered(collection, shuffleSeed: shuffleSeed)
        }
        // A saved list on the watch can be older than the server's, so the song is found by id
        // when its row has moved.
        let matches = songs.indices.contains(index) && songs[index].id == trackID
        guard let row = matches ? index : songs.firstIndex(where: { $0.id == trackID }) else {
            throw WatchFailure.notFound
        }
        let isLoaded = row == currentRow
        // The paused row only needs to move; loading the queue again would drop its shuffle state.
        if !isLoaded { try await player.play(tracks: songs, startIndex: row) }
        if position.isFinite, position > 0 { await player.seek(to: position) }
        if isLoaded { await player.resume() }
    }

    private func ordered(_ collection: WatchCollection, shuffleSeed: UInt64?) async throws -> [DisplayableSong] {
        let songs = try await songs(in: collection)
        guard let shuffleSeed else { return songs }
        var generator = WatchShuffleGenerator(state: shuffleSeed)
        return songs.shuffled(using: &generator)
    }

    // MARK: - Library

    private func items(in source: WatchBrowseSource) async throws -> [WatchItem] {
        switch source {
        case .playlists:
            return try await library.playlists().map {
                WatchItem(id: $0.id, kind: .playlist, title: $0.name, subtitle: nil, artworkID: $0.coverArt)
            }
        case .recentAlbums:
            return try await library.recentlyAddedAlbums(size: Self.recentAlbumCount).map(Self.item)
        case .artists:
            return try await library.artists().flatMap(\.artist).map {
                WatchItem(id: $0.id, kind: .artist, title: $0.name, subtitle: nil, artworkID: $0.coverArt)
            }
        case .artistShelf(let id, let kind):
            return try await releases(ofArtist: id).shelves.first { $0.kind == kind }?.albums.map(Self.item) ?? []
        case .similarArtists(let id):
            let similar = try await library.getArtistInfo(forArtistID: id, count: Self.similarArtistCount).similarArtist ?? []
            // Servers give artists outside the library an empty id or -1.
            return similar.filter { !$0.id.isEmpty && $0.id != "-1" }.map {
                WatchItem(id: $0.id, kind: .artist, title: $0.name, subtitle: nil, artworkID: $0.coverArt)
            }
        case .recentlyPlayed:
            return try await library.recentlyPlayedAlbums(size: Self.gridAlbumCount).map(Self.item)
        case .albums:
            let albums = try await library.allAlbums()
            return await library.presentedAlbums(albums).map(Self.item)
        case .suggestions:
            return try await suggestions().map(Self.item)
        case .radio:
            return try await radio.listStations(forceRefresh: false).map {
                WatchItem(id: $0.id, kind: .station, title: $0.name, subtitle: nil, artworkID: $0.coverArt)
            }
        case .search(let query):
            let found = try await library.search(query)
            let artists = (found.artist ?? []).map {
                WatchItem(id: $0.id, kind: .artist, title: $0.name, subtitle: nil, artworkID: $0.coverArt)
            }
            return artists + (await library.presentedAlbums(found.album ?? [])).map(Self.item)
        }
    }

    private func albumPage(id: String) async throws -> WatchAlbumPage {
        let album = try await library.displayAlbum(id: id)
        let isFavorite = await MainActor.run { favorites.isFavorite(itemType: .album, itemId: album.id) }
        return WatchAlbumPage(id: album.id, title: album.name, artist: album.artist, artistID: album.artistId,
                              artworkID: album.coverArt, isFavorite: isFavorite)
    }

    private func artistPage(id: String) async throws -> WatchArtistPage {
        let (artist, shelves, latest) = try await releases(ofArtist: id)
        let isFavorite = await MainActor.run { favorites.isFavorite(itemType: .artist, itemId: artist.id) }
        return WatchArtistPage(
            id: artist.id, name: artist.name, artworkID: artist.coverArt, isFavorite: isFavorite,
            latest: latest.map(Self.item),
            shelves: shelves.map { shelf in
                WatchShelf(kind: shelf.kind, items: shelf.albums.prefix(WatchShelf.length).map(Self.item),
                           hasMore: shelf.albums.count > WatchShelf.length)
            })
    }

    /// The headings of the iPhone's artist page, with other artists' releases apart.
    private func releases(
        ofArtist id: String
    ) async throws -> (artist: ArtistID3, shelves: [(kind: WatchShelf.Kind, albums: [AlbumID3])], latest: AlbumID3?) {
        let artist = try await library.artist(id: id)
        // Atmos variants appear once, as they do on the iPhone.
        let albums = await library.presentedAlbums(artist.album ?? [])
        let isOwn = { (album: AlbumID3) in
            guard let owner = album.artistId else { return true }
            return owner == artist.id || album.artists?.contains { $0.id == artist.id } == true
        }
        let own = albums.filter(isOwn)
        var shelves = ArtistAlbumCategorizer.sections(from: own).map { section, albums in
            let kind: WatchShelf.Kind = switch section {
            case .albums: .albums
            case .singles: .singles
            case .compilations: .compilations
            case .live: .live
            }
            return (kind: kind, albums: albums)
        }
        shelves.append((.featuring, ArtistAlbumCategorizer.sortedByNewest(albums.filter { !isOwn($0) })))
        return (artist, shelves.filter { !$0.albums.isEmpty }, ArtistAlbumCategorizer.sortedByNewest(own).first)
    }

    private func suggestions() async throws -> [AlbumID3] {
        if let artistID = await MainActor.run(body: { playerState.currentTrack?.artistId }) {
            let albums = try await library.artist(id: artistID).album ?? []
            let shown = await library.presentedAlbums(albums)
            if !shown.isEmpty { return Array(shown.prefix(Self.gridAlbumCount)) }
        }
        let random = try await library.randomAlbums(size: Self.gridAlbumCount)
        return await library.presentedAlbums(random)
    }

    private func songs(in collection: WatchCollection) async throws -> [DisplayableSong] {
        let entries: [Song]
        var fallbackCoverID: String?
        switch collection {
        case .album(let id):
            let album = try await library.displayAlbum(id: id)
            entries = album.song ?? []
            fallbackCoverID = album.coverArt
        case .playlist(let id):
            entries = try await library.playlist(id: id).entry ?? []
        case .favorites:
            entries = try await library.getStarred2().song ?? []
        case .topSongs(let artistID):
            let name = try await library.artist(id: artistID).name
            return try await library.topSongs(artist: name, count: Self.topSongCount)
        case .artist(let id):
            return try await library.fetchAllTracks(forArtistID: id)
        }
        return try await DisplayableSong.prepare(entries, downloadedIDs: [], fallbackCoverArtID: fallbackCoverID)
    }

    private func play(_ collection: WatchCollection, startIndex: Int?, trackID: String?, shuffled: Bool) async throws {
        var songs = try await songs(in: collection)
        guard !songs.isEmpty else { throw WatchFailure.notFound }
        var first = 0
        if let startIndex {
            guard songs.indices.contains(startIndex), songs[startIndex].id == trackID else { throw WatchFailure.notFound }
            first = startIndex
        } else if shuffled {
            // Shuffle mixes only the rows after the playing one, so the random opener moves to
            // the front; starting in the middle would leave the earlier songs unplayed.
            let opener = songs.remove(at: songs.indices.randomElement() ?? 0)
            songs.insert(opener, at: 0)
        }
        try await player.play(tracks: songs, startIndex: first)
        if shuffled, await MainActor.run(body: { !playerState.isShuffled }) {
            await player.toggleShuffle()
        }
    }

    // MARK: - Mapping

    private static func track(_ song: DisplayableSong, index: Int) -> WatchTrack {
        WatchTrack(trackID: song.id, index: index, title: song.title, artist: song.artist, duration: song.duration)
    }

    private static func item(_ album: AlbumID3) -> WatchItem {
        WatchItem(id: album.id, kind: .album, title: album.name, subtitle: album.artist, artworkID: album.coverArt,
                  year: album.year)
    }
}
