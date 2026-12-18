// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Network
import SwiftSonic

/// Answers the library requests straight from the music server while the iPhone is out of
/// reach, with the token the iPhone gave the watch. The iPhone's player, queue, favorites and
/// radio stay the iPhone's.
actor WatchServer {
    private static let albumPage = 40
    private static let homeAlbums = 20

    private let account: WatchAccount
    private let client: SwiftSonicClient
    private let session: URLSession

    init(account: WatchAccount) {
        self.account = account
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 20
        configuration.waitsForConnectivity = false
        configuration.httpAdditionalHeaders = account.headers
        session = URLSession(configuration: configuration)
        client = SwiftSonicClient(
            configuration: ServerConfiguration(
                serverURL: account.serverURL,
                auth: .saltedToken(username: account.username, token: account.token, salt: account.salt),
                clientName: "Luma", requestTimeout: 20, resourceTimeout: 30),
            transport: WatchHeaderTransport(headers: account.headers, base: URLSessionTransport(session: session)),
            retryPolicy: .none)
    }

    /// Nil when only the iPhone can answer.
    func reply(to request: WatchRequest) async -> WatchReply? {
        do {
            switch request {
            case .browse(.radio, _):
                return nil
            case .browse(let source, let offset):
                return .items(try await items(in: source, offset: offset))
            case .album(let id):
                let album = try await client.getAlbum(id: id)
                return .album(WatchAlbumPage(id: album.id, title: album.name, artist: album.artist,
                                             artistID: album.artistId, artworkID: album.coverArt,
                                             isFavorite: album.starred != nil))
            case .artist(let id):
                return .artist(try await artistPage(id: id))
            case .tracks(let collection, let offset):
                let tracks = try await songs(in: collection).enumerated().map { Self.track($1, index: $0) }
                return .tracks(.slice(tracks, offset: offset))
            case .streams(.collection(let collection, let shuffleSeed), let offset, let lowBandwidth):
                return .streams(try await page(collection, shuffleSeed: shuffleSeed, offset: offset,
                                               options: .init(lowBandwidth: lowBandwidth)))
            case .download(let collection, let offset):
                return .streams(try await page(collection, shuffleSeed: nil, offset: offset,
                                               options: .init(forDownload: true)))
            case .artwork(let id, let pixels):
                guard let url = client.coverArtURL(id: id, size: pixels) else { return .failure(.notFound) }
                let (data, response) = try await session.data(from: url)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { return .failure(.notFound) }
                return .artwork(data)
            default:
                return nil
            }
        } catch let failure as WatchFailure {
            return .failure(failure)
        } catch {
            return .failure(.unavailable)
        }
    }

    private func items(in source: WatchBrowseSource, offset: Int) async throws -> WatchPage<WatchItem> {
        switch source {
        case .playlists:
            let playlists = try await client.getPlaylists().map {
                WatchItem(id: $0.id, kind: .playlist, title: $0.name, subtitle: nil, artworkID: $0.coverArt)
            }
            return .slice(playlists, offset: offset)
        case .artists:
            let artists = try await client.getArtists().flatMap(\.artist).map(Self.item)
            return .slice(artists, offset: offset)
        case .artistShelf(let id, let kind):
            let artist = try await client.getArtist(id: id)
            return .slice((Self.shelves(of: artist)[kind] ?? []).map(Self.item), offset: offset)
        case .similarArtists(let id):
            let similar = try await client.getArtistInfo2(id: id, count: 10).similarArtist ?? []
            return .slice(similar.filter { !$0.id.isEmpty && $0.id != "-1" }.map(Self.item), offset: offset)
        case .albums:
            // The server pages the full list itself.
            let albums = try await client.getAlbumList2(type: .alphabeticalByName, size: Self.albumPage, offset: offset)
            return WatchPage(elements: albums.map(Self.item),
                             nextOffset: albums.count == Self.albumPage ? offset + albums.count : nil)
        case .recentAlbums:
            return .slice(try await client.getAlbumList2(type: .newest, size: Self.albumPage).map(Self.item),
                          offset: offset)
        case .recentlyPlayed:
            return .slice(try await client.getAlbumList2(type: .recent, size: Self.homeAlbums).map(Self.item),
                          offset: offset)
        case .suggestions:
            return .slice(try await client.getAlbumList2(type: .random, size: Self.homeAlbums).map(Self.item),
                          offset: offset)
        case .search(let query):
            let found = try await client.search3(query, artistCount: 10, albumCount: 20, songCount: 0)
            let artists = (found.artist ?? []).map(Self.item)
            return .slice(artists + (found.album ?? []).map(Self.item), offset: offset)
        case .radio:
            return WatchPage(elements: [], nextOffset: nil)
        }
    }

    private func songs(in collection: WatchCollection) async throws -> [Song] {
        switch collection {
        case .album(let id): try await client.getAlbum(id: id).song ?? []
        case .playlist(let id): try await client.getPlaylist(id: id).entry ?? []
        case .favorites: try await client.getStarred2().song ?? []
        case .topSongs(let artistID):
            try await client.getTopSongs(artist: client.getArtist(id: artistID).name, count: 25)
        case .artist(let id):
            try await allSongs(ofArtist: id)
        }
    }

    private func allSongs(ofArtist id: String) async throws -> [Song] {
        let albums = Self.newestFirst(try await client.getArtist(id: id).album ?? [])
        var songs: [Song] = []
        for album in albums { songs += try await client.getAlbum(id: album.id).song ?? [] }
        return songs
    }

    private func artistPage(id: String) async throws -> WatchArtistPage {
        let artist = try await client.getArtist(id: id)
        let shelves = Self.shelves(of: artist)
        let order: [WatchShelf.Kind] = [.albums, .singles, .live, .compilations, .featuring]
        let own = shelves.filter { $0.key != .featuring }.flatMap(\.value)
        return WatchArtistPage(
            id: artist.id, name: artist.name, artworkID: artist.coverArt, isFavorite: artist.starred != nil,
            latest: Self.newestFirst(own).first.map(Self.item),
            shelves: order.compactMap { kind in
                guard let albums = shelves[kind] else { return nil }
                return WatchShelf(kind: kind, items: albums.prefix(WatchShelf.length).map(Self.item),
                                  hasMore: albums.count > WatchShelf.length)
            })
    }

    /// By the server's release types only; the iPhone also reads titles and genres.
    private static func shelves(of artist: ArtistID3) -> [WatchShelf.Kind: [AlbumID3]] {
        Dictionary(grouping: newestFirst(artist.album ?? [])) { album in
            if let owner = album.artistId, owner != artist.id, album.artists?.contains(where: { $0.id == artist.id }) != true {
                return .featuring
            }
            let types = (album.releaseTypes ?? []).map { $0.lowercased() }
            if types.contains("live") { return .live }
            if album.isCompilation == true || types.contains("compilation") { return .compilations }
            return types.contains("single") || types.contains("ep") ? .singles : .albums
        }
    }

    private static func newestFirst(_ albums: [AlbumID3]) -> [AlbumID3] {
        albums.sorted { ($0.year ?? 0, $1.name) > ($1.year ?? 0, $0.name) }
    }

    private func page(_ collection: WatchCollection, shuffleSeed: UInt64?, offset: Int,
                      options: WatchStreamSigner.Options) async throws -> WatchStreamPage {
        var songs = try await songs(in: collection)
        if let shuffleSeed {
            var generator = WatchShuffleGenerator(state: shuffleSeed)
            songs.shuffle(using: &generator)
        }
        let start = min(max(0, offset), songs.count)
        let end = min(start + WatchLink.streamPageSize, songs.count)
        let slice = Array(songs[start..<end])
        guard !slice.isEmpty else { throw WatchFailure.notFound }
        let requested = slice.map {
            WatchStreamSigner.Song(id: $0.id, format: $0.suffix, bitRateKbps: $0.bitRate)
        }
        guard let signed = await WatchStreamSigner.addresses(for: requested, client: client, options: options),
              signed.addresses.count == slice.count else { throw WatchFailure.unavailable }
        let streams = zip(slice, signed.addresses).enumerated().map { row, pair in
            let (song, address) = pair
            return WatchStream(track: Self.track(song, index: start + row), album: song.album,
                               artworkID: song.coverArt, url: address.url,
                               fileExtension: address.fileExtension, fallbackURL: address.fallbackURL,
                               artistID: song.artistId, albumID: song.albumId)
        }
        return WatchStreamPage(streams: streams, headers: account.headers,
                               nextOffset: end < songs.count ? end : nil,
                               position: 0, skippedByServer: 0, repeatMode: .off, library: account.library)
    }

    private static func track(_ song: Song, index: Int) -> WatchTrack {
        WatchTrack(trackID: song.id, index: index, title: song.title, artist: song.artist,
                   duration: TimeInterval(song.duration ?? 0), artworkID: song.coverArt)
    }

    private static func item(_ album: AlbumID3) -> WatchItem {
        WatchItem(id: album.id, kind: .album, title: album.name, subtitle: album.artist, artworkID: album.coverArt,
                  year: album.year)
    }

    private static func item(_ artist: ArtistID3) -> WatchItem {
        WatchItem(id: artist.id, kind: .artist, title: artist.name, subtitle: nil, artworkID: artist.coverArt)
    }
}

/// Adds the account's custom headers, such as a reverse proxy's, to every request.
private nonisolated struct WatchHeaderTransport: HTTPTransport {
    let headers: [String: String]
    let base: URLSessionTransport

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var request = request
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        return try await base.data(for: request)
    }
}

/// Whether the watch is on Wi-Fi. Cellular and the iPhone's Bluetooth connection ask the
/// server for a smaller stream.
@MainActor
final class WatchNetwork {
    static let shared = WatchNetwork()
    private(set) var isLowBandwidth = false
    private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let fast = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
            let low = path.status == .satisfied && (!fast || path.isConstrained)
            // Unwrapped here so the task captures a constant, not the weak variable.
            guard let self else { return }
            Task { @MainActor in self.isLowBandwidth = low }
        }
        monitor.start(queue: DispatchQueue(label: "app.luma.watch.network"))
    }
}
