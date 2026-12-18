// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import MediaPlayer
import SwiftSonic
import CoreGraphics
import ImageIO
import UIKit
import Testing
@testable import Luma

@MainActor
@Suite("Downloaded player artwork")
struct DownloadedPlayerArtworkTests {
    init() { enableAppleLookupForTests() }

    @Test func playbackUsesKnownAlbumCoverWhenTrackMetadataOmitsIt() async throws {
        let container = try AppContainer(inMemory: true, engine: FakePlaybackEngine())
        let server = ServerConfig(displayName: "Artwork fallback", baseURL: "https://example.invalid", username: "test")
        container.serverState.activeServer = ServerSnapshot(from: server)
        let album = AlbumID3(id: "fallback-album", name: "Album", songCount: 1, duration: 100, coverArt: "saved-album-cover")
        await container.libraryIndexService.registerAlbumVersions([album], serverId: server.id)
        let song = DisplayableSong(id: "metadata-without-cover", title: "Song", albumId: album.id)
        #expect(container.playbackCoverId(for: song) == "saved-album-cover")
        let alternate = DisplayableSong(id: "alternate", title: "Alternate", albumId: album.id, coverArtId: "alternate-track-cover")
        #expect(container.playbackCoverId(for: alternate) == "alternate-track-cover")
        let data = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVQI12NgAAAAAgAB4iG8MwAAAABJRU5ErkJggg=="))
        await container.downloadService.persistCover(data, forId: "saved-album-cover")
        defer { Task { await container.downloadService.removeCover(forId: "saved-album-cover", serverId: server.id) } }
        container.serverState.isExpensive = true
        container.serverState.isCellularConnection = true
        #expect(await container.artworkImageCache.load(coverArtId: container.playbackCoverId(for: song), tier: .hero) != nil)
        container.serverState.activeServer = ServerSnapshot(from: ServerConfig(displayName: "Other", baseURL: "https://other.invalid", username: "other"))
        // The other account may resolve its own album ID, never this account's cached mapping.
        #expect(container.playbackCoverId(for: song) == song.albumId)
    }

    @Test func earlyTrackPublicationFindsPreparedOriginalBeforeAnyURLResolution() async throws {
        let container = try AppContainer(inMemory: true, engine: FakePlaybackEngine())
        let account = ServerConfig(displayName: "Early local cover", baseURL: "https://example.invalid", username: "test")
        container.serverState.activeServer = ServerSnapshot(from: account)
        container.serverState.isOnline = false
        let coverID = "saved-art-\(UUID())"
        let bytes = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVQI12NgAAAAAgAB4iG8MwAAAABJRU5ErkJggg=="))
        await container.downloadService.persistCover(bytes, forId: OriginalArtwork.storageID(coverID), serverId: account.id)
        let service = NowPlayingService(playerService: MockPlayerService(), artworkImageCache: container.artworkImageCache,
            serverState: container.serverState, preparedCoverIdProvider: { _ in coverID })
        await service.publishTrackChange(NowPlayingSnapshot(title: "Local first", artist: "Artist", album: "Album",
            duration: 200, position: 0, playbackRate: 0, artworkURL: nil, artworkHeaders: [:], coverArtId: nil,
            albumId: "album-with-different-id", isLiveStream: false, radioStationName: nil, isrc: nil, trackId: "song"))
        let early = await service.localArtworkTask
        await early?.value
        #expect(await service.hasArtwork)
        #expect(container.artworkImageCache.cachedImage(for: coverID, tier: .hero) != nil)
        #expect(NowPlayingMetadataSink.info?[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork != nil)
        // A system metadata reset must not leave the cached hasArtwork flag authoritative.
        var metadata = NowPlayingMetadataSink.info
        metadata?.removeValue(forKey: MPMediaItemPropertyArtwork)
        NowPlayingMetadataSink.info = metadata
        let current = try #require(await service.currentSong)
        await service.update(with: current.updatingPlayback(position: 30, rate: 0, duration: 200))
        #expect(NowPlayingMetadataSink.info?[MPMediaItemPropertyArtwork] is MPMediaItemArtwork)
        #expect((NowPlayingMetadataSink.info?[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double) == 30)
        await service.stop()
        await container.downloadService.removeCover(forId: OriginalArtwork.storageID(coverID), serverId: account.id)
    }

    @Test(.enabled(if: enableAppleLookupForTests()))
    func cachedCoverIsVisibleWhileDedicatedArtworkIsLoading() async throws {
        let container = try AppContainer(inMemory: true, engine: FakePlaybackEngine())
        let account = ServerConfig(displayName: "Dedicated cover", baseURL: "https://example.invalid", username: "test")
        container.serverState.activeServer = ServerSnapshot(from: account)
        let coverID = "fallback-\(UUID())"
        let bytes = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVQI12NgAAAAAgAB4iG8MwAAAABJRU5ErkJggg=="))
        await container.downloadService.persistCover(bytes, forId: coverID, serverId: account.id)
        defer { Task { await container.downloadService.removeCover(forId: coverID, serverId: account.id) } }
        try #require(await container.artworkImageCache.load(coverArtId: coverID, tier: .hero, allowNetwork: false) != nil)

        let gate = AsyncStream<Void>.makeStream()
        defer { gate.continuation.finish() }
        let library = SearchLibraryStub()
        library.albumOperation = { _ in
            for await _ in gate.stream {}
            throw URLError(.resourceUnavailable)
        }
        let loader = ApplePlaybackArtworkLoader(libraryService: library, libraryIndex: container.libraryIndexService,
                                                serverState: container.serverState)
        let service = NowPlayingService(playerService: MockPlayerService(), artworkImageCache: container.artworkImageCache,
                                        serverState: container.serverState, applePlaybackArtwork: loader)
        let snapshot = NowPlayingSnapshot(title: "Wait for Apple artwork", artist: "Artist", album: "Album",
            duration: 200, position: 0, playbackRate: 0, artworkURL: nil, artworkHeaders: [:], coverArtId: coverID,
            albumId: "album-\(UUID())", isLiveStream: false, radioStationName: nil, isrc: nil, trackId: "waiting-song")

        await service.publishTrackChange(snapshot)
        // Dedicated artwork exists from iOS 26; the cached cover must show either way.
        let lookup = await service.dedicatedArtworkTask
        if #available(iOS 26.0, *) { #expect(lookup != nil) } else { #expect(lookup == nil) }
        #expect(NowPlayingMetadataSink.info?[MPMediaItemPropertyTitle] as? String == snapshot.title)
        #expect(NowPlayingMetadataSink.info?[MPMediaItemPropertyArtwork] is MPMediaItemArtwork)

        gate.continuation.finish()
        await lookup?.value
        #expect(NowPlayingMetadataSink.info?[MPMediaItemPropertyArtwork] is MPMediaItemArtwork)
        await service.stop()
    }

    @Test func explicitTrackCoverNeverFallsBackToAnUnrelatedAlbumImage() async throws {
        let container = try AppContainer(inMemory: true, engine: FakePlaybackEngine())
        let account = ServerConfig(displayName: "Distinct cover", baseURL: "https://example.invalid", username: "test")
        container.serverState.activeServer = ServerSnapshot(from: account)
        container.serverState.isOnline = false
        let coverID = "unrelated-art-\(UUID())"
        let bytes = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVQI12NgAAAAAgAB4iG8MwAAAABJRU5ErkJggg=="))
        await container.downloadService.persistCover(bytes, forId: OriginalArtwork.storageID(coverID), serverId: account.id)
        let service = NowPlayingService(playerService: MockPlayerService(), artworkImageCache: container.artworkImageCache,
            serverState: container.serverState, preparedCoverIdProvider: { _ in coverID })
        await service.publishTrackChange(NowPlayingSnapshot(title: "Alternate", artist: "Artist", album: "Album",
            duration: 200, position: 0, playbackRate: 0, artworkURL: nil, artworkHeaders: [:], coverArtId: "distinct-missing-\(UUID())",
            albumId: "album", isLiveStream: false, radioStationName: nil, isrc: nil, trackId: "alternate"))
        let early = await service.localArtworkTask
        await early?.value
        #expect(!(await service.hasArtwork))
        #expect(NowPlayingMetadataSink.info?[MPMediaItemPropertyArtwork] == nil)
        await service.stop()
        await container.downloadService.removeCover(forId: OriginalArtwork.storageID(coverID), serverId: account.id)
    }

    @Test func permanentCoverIsAvailableWithoutNetworkOrTieredCache() async throws {
        let container = try AppContainer(inMemory: true, engine: FakePlaybackEngine())
        container.serverState.activeServer = ServerSnapshot(from: ServerConfig(
            displayName: "Artwork test", baseURL: "https://example.invalid", username: "test"
        ))
        let id = "downloaded-artwork-test-\(UUID().uuidString)"
        let data = try #require(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVQI12NgAAAAAgAB4iG8MwAAAABJRU5ErkJggg=="
        ))
        await container.downloadService.persistCover(data, forId: id)
        container.serverState.isOnline = false

        // A freshly opened player has no RAM hit and no {id}@hero derivative. The permanent
        // download must be decoded locally for the selected offline account, without networking.
        let image = await container.artworkImageCache.load(coverArtId: id, tier: .hero, allowNetwork: false)
        await container.downloadService.removeCover(forId: id)
        #expect(image != nil)
        #expect(container.artworkImageCache.cached(for: id, tier: .hero) != nil)
    }
}

nonisolated private final class OriginalCoverProtocol: URLProtocol, @unchecked Sendable {
    static func originalBytes() -> Data {
        let context = CGContext(data: nil, width: 2400, height: 1600, bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 2400, height: 1600))
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "original.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "image/png"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.originalBytes())
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor
@Suite("Original artwork persistence")
struct OriginalArtworkTests {
    @Test func firstHeroRequestDownloadsOriginalBytesAndReusesThemOffline() async throws {
        let container = try AppContainer(inMemory: true, engine: FakePlaybackEngine())
        let account = ServerConfig(displayName: "First hero", baseURL: "https://original.test", username: "test")
        container.serverState.activeServer = ServerSnapshot(from: account)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [OriginalCoverProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let library = SearchLibraryStub()
        library.coverURL = URL(string: "https://original.test/cover")
        let cache = ArtworkImageCache(downloadService: container.downloadService, libraryService: library, session: session)
        let id = "first-hero-\(UUID())"
        let hero = try #require(await cache.load(coverArtId: id, tier: .hero))
        #expect(hero.size.width == 1200)
        #expect(library.coverSizes.count == 1 && library.coverSizes[0] == nil)
        let file = try #require(await container.downloadService.localCoverArtURL(forId: OriginalArtwork.storageID(id)))
        #expect(try Data(contentsOf: file) == OriginalCoverProtocol.originalBytes())
        #expect(await cache.load(coverArtId: id, tier: .hero, allowNetwork: false) != nil)
        #expect(library.coverSizes.count == 1)
        await container.downloadService.removeCover(forId: OriginalArtwork.storageID(id), serverId: account.id)
    }

    @Test func originalReplacesStreamingThumbnailWithoutResizingStoredBytes() async throws {
        let container = try AppContainer(inMemory: true, engine: FakePlaybackEngine())
        container.serverState.activeServer = ServerSnapshot(from: ServerConfig(displayName: "Original test", baseURL: "https://original.test", username: "test"))
        let id = "original-test-\(UUID().uuidString)"
        let small = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVQI12NgAAAAAgAB4iG8MwAAAABJRU5ErkJggg=="))
        await container.downloadService.persistCover(small, forId: "\(id)@hero")
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [OriginalCoverProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let library = SearchLibraryStub()
        library.coverURL = URL(string: "https://original.test/cover")
        let cache = ArtworkImageCache(downloadService: container.downloadService, libraryService: library, session: session)
        let old = await cache.load(coverArtId: id, tier: .hero, allowNetwork: false)
        #expect(old?.size.width == 1)
        #expect(await cache.downloadOriginalAndCacheAsHero(coverArtId: id))
        #expect(library.coverSizes.count == 1 && library.coverSizes[0] == nil)
        let originalURL = try #require(await container.downloadService.localCoverArtURL(forId: OriginalArtwork.storageID(id)))
        #expect(await container.downloadService.localCoverArtURL(forId: id) == originalURL)
        let stored = try Data(contentsOf: originalURL)
        #expect(stored == OriginalCoverProtocol.originalBytes())
        let source = try #require(CGImageSourceCreateWithData(stored as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(properties[kCGImagePropertyPixelWidth] as? Int == 2400)
        // Decoding stays bounded for memory; a full-size original remains on disk.
        let preferred = await cache.load(coverArtId: id, tier: .hero, allowNetwork: false)
        #expect(preferred?.size.width == 1200)
        #expect(await cache.downloadOriginalAndCacheAsHero(coverArtId: id))
        #expect(library.coverSizes.count == 1)
        await container.downloadService.removeCover(forId: OriginalArtwork.storageID(id))
        await container.downloadService.removeCover(forId: "\(id)@hero")
    }
}
