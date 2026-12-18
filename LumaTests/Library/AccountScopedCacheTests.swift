// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import SwiftData
import SwiftSonic
import Testing
import Synchronization
@testable import Luma


@Suite("Caches and pins stay inside their account", .serialized)
@MainActor
struct AccountScopedCacheTests: OfflineAccountSuite {
    @Test func personalMixesDoNotCarryAnOldAccountsTracksIntoANewBuild() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let a = try #require(f.server.state.activeServer)
        let mixes = PersonalMixService(libraryService: f.library, statsService: StatsService(modelContainer: f.model), serverState: f.server.state)
        #expect(await mixes.mixes(serverId: a.id.uuidString, limit: 1).first?.tracks.first?.id == "a-0")
        activate("b", f)
        let b = try #require(f.server.state.activeServer)
        #expect(await mixes.mixes(serverId: b.id.uuidString, limit: 1).first?.tracks.first?.id == "b-0")
        activate("a", f, snapshot: a)
        await f.transport.hold(host: "a", endpoint: "getAlbum")
        let old = Task { await mixes.mix(kind: .newMusic, serverId: a.id.uuidString, forceRefresh: true) }
        try await waitUntil { await f.transport.isHeld(host: "a", endpoint: "getAlbum") }
        activate("b", f, snapshot: b)
        #expect(await mixes.mixes(serverId: b.id.uuidString, limit: 1).first?.tracks.first?.id == "b-0")
        await f.transport.release(host: "a", endpoint: "getAlbum")
        #expect(await old.value == nil)
        #expect(await mixes.mixes(serverId: b.id.uuidString, limit: 1).first?.tracks.first?.id == "b-0")
    }

    @Test func clearingArtworkIncludesPreparedOriginalsButPreservesOfflineDownloadCovers() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let sid = try #require(f.server.state.activeServer?.id)
        for id in ["same", "same@thumb", "same@hero", "same@original-v1"] {
            await f.downloads.persistCover(Data([1]), forId: id, serverId: sid)
        }
        let original = try #require(await f.downloads.localCoverArtURL(forId: "same@original-v1", serverId: sid))
        let thumb = try #require(await f.downloads.localCoverArtURL(forId: "same@thumb", serverId: sid))
        await storage(f).clear(.artwork)
        #expect(!FileManager.default.fileExists(atPath: original.path))
        #expect(!FileManager.default.fileExists(atPath: thumb.path))
        let offline = await f.downloads.localCoverArtURL(forId: "same", serverId: sid)
        #expect(offline != nil)
    }

    @Test(arguments: ["getAlbum", "getArtist", "getArtistInfo2", "getAlbumList2", "getStarred2", "getInternetRadioStations"])
    func lateResponsesCannotReplaceTheNewAccountsCache(endpoint: String) async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        await f.transport.hold(host: "a", endpoint: endpoint)
        let old = Task { try await read(endpoint, f) }
        try await waitUntil { await f.transport.isHeld(host: "a", endpoint: endpoint) }
        activate("b", f)
        #expect(try await read(endpoint, f) == "b")
        await f.transport.release(host: "a", endpoint: endpoint)
        await #expect(throws: CancellationError.self) { try await old.value }
        #expect(try await read(endpoint, f) == "b")
    }

    @Test func anOldFlightCannotRemoveTheNewAccountsPendingFlight() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        await f.transport.hold(host: "a", endpoint: "getAlbum")
        let a = Task { try await f.library.album(id: "same") }
        try await waitUntil { await f.transport.isHeld(host: "a", endpoint: "getAlbum") }
        activate("b", f)
        await f.transport.hold(host: "b", endpoint: "getAlbum")
        let b = Task { try await f.library.album(id: "same") }
        try await waitUntil { await f.transport.isHeld(host: "b", endpoint: "getAlbum") }
        await f.transport.release(host: "a", endpoint: "getAlbum")
        _ = await a.result
        let joined = Task { try await f.library.album(id: "same") }
        await Task.yield()
        await f.transport.release(host: "b", endpoint: "getAlbum")
        #expect(try await b.value.name == "b")
        #expect(try await joined.value.name == "b")
        #expect(await f.transport.count(host: "b", endpoint: "getAlbum") == 1)
    }

    @Test func shortPagesContinueAndRepeatingPagesStopWithoutARequestStorm() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        await f.transport.setPaging(repeating: false)
        #expect(try await f.library.allAlbums().map(\.id) == ["1", "2", "3", "4"])
        #expect(await f.transport.count(host: "a", endpoint: "getAlbumList2") == 3)
        await f.library.invalidateClientCache()
        await f.transport.setPaging(repeating: true)
        #expect(try await f.library.allAlbums().map(\.id) == ["1", "2"])
        #expect(await f.transport.count(host: "a", endpoint: "getAlbumList2") == 5)
    }

    @Test func pinsWithTheSameRemoteIDRemainIndependentAndLegacyRowsRemainReadable() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let a = try #require(f.server.state.activeServer)
        let legacy = PinnedItem(itemType: .album, itemId: "same", displayName: "A", displaySubtitle: "", coverArtId: nil, serverId: a.id, sortOrder: 0)
        legacy.id = "album:same"
        f.model.mainContext.insert(legacy)
        try f.model.mainContext.save()
        let pins = PinService(modelContainer: f.model, serverState: f.server.state)
        #expect(pins.isPinned(itemType: .album, itemId: "same"))
        activate("b", f)
        let b = try #require(f.server.state.activeServer)
        #expect(!pins.isPinned(itemType: .album, itemId: "same"))
        #expect(pins.currentPinnedCount() == 0)
        try pins.pin(itemType: .album, itemId: "same", displayName: "B", displaySubtitle: "", coverArtId: nil, serverId: b.id)
        #expect(pins.currentPinnedCount() == 1)
        #expect(try ModelContext(f.model).fetchCount(FetchDescriptor<PinnedItem>()) == 2)
        pins.unpin(itemType: .album, itemId: "same")
        activate("a", f, snapshot: a)
        #expect(pins.isPinned(itemType: .album, itemId: "same"))
        #expect(try ModelContext(f.model).fetchCount(FetchDescriptor<PinnedItem>()) == 1)
    }

    @Test func opaqueCoverIDsAndRAMImagesAreScopedToTheAccount() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let a = try #require(f.server.state.activeServer)
        let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVQI12NgAAAAAgAB4iG8MwAAAABJRU5ErkJggg=="))
        let id = "../folder/커버?name"
        await f.downloads.persistCover(png, forId: id, serverId: a.id)
        let aURL = try #require(await f.downloads.localCoverArtURL(forId: id, serverId: a.id))
        #expect(aURL.deletingLastPathComponent() == f.root.appendingPathComponent("coverarts", isDirectory: true))
        let cache = ArtworkImageCache(downloadService: f.downloads, libraryService: f.library, serverService: f.server)
        #expect(await cache.load(coverArtId: id, allowNetwork: false) != nil)
        #expect(cache.cached(for: id) != nil)
        activate("b", f)
        let b = try #require(f.server.state.activeServer)
        #expect(cache.cached(for: id) == nil)
        #expect(await f.downloads.localCoverArtURL(forId: id, serverId: b.id) == nil)
        await f.downloads.persistCover(png, forId: id, serverId: b.id)
        let bURL = try #require(await f.downloads.localCoverArtURL(forId: id, serverId: b.id))
        #expect(aURL != bURL)
        await f.downloads.removeCover(forId: id, serverId: b.id)
        #expect(FileManager.default.fileExists(atPath: aURL.path))
        #expect(!FileManager.default.fileExists(atPath: bURL.path))
    }

    @Test func aLateArtworkCredentialResponseCannotSendMixedHeadersOrFillRAM() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubImageProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        StubImageProtocol.reset()
        let cache = ArtworkImageCache(downloadService: f.downloads, libraryService: f.library, serverService: f.server, session: session)
        var pending: CheckedContinuation<ServerCredentials, any Error>?
        f.server.credentialsOperation = { try await withCheckedThrowingContinuation { pending = $0 } }
        let load = Task { await cache.load(coverArtId: "same", playbackPriority: true) }
        try await waitUntil { pending != nil }
        activate("b", f)
        pending?.resume(returning: ServerCredentials(password: "b", customHeaders: ["X-Account": "b"]))
        #expect(await load.value == nil)
        #expect(StubImageProtocol.requestCount == 0)
        #expect(cache.cached(for: "same") == nil)
    }

    @Test func legacyCoverMigrationRequiresAnUnambiguousOwnerAndGCPreservesOtherAccounts() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let a = try #require(f.server.state.activeServer)
        let directory = f.root.appendingPathComponent("coverarts")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data([1]).write(to: directory.appendingPathComponent("legacy"))
        f.model.mainContext.insert(DownloadedAlbum(albumId: "album", serverId: a.id, name: "A", tracksCount: 0, totalTracksCount: 1, coverArtId: "legacy"))
        try f.model.mainContext.save()
        let migrated = try #require(await f.downloads.localCoverArtURL(forId: "legacy", serverId: a.id))
        #expect(migrated.lastPathComponent.hasPrefix(a.id.uuidString))
        activate("b", f)
        let b = try #require(f.server.state.activeServer)
        #expect(await f.downloads.localCoverArtURL(forId: "legacy", serverId: b.id) == nil)
        await f.downloads.persistCover(Data([2]), forId: "same", serverId: b.id)
        let bCover = try #require(await f.downloads.localCoverArtURL(forId: "same", serverId: b.id))
        activate("a", f, snapshot: a)
        _ = await f.downloads.garbageCollectOrphanedCovers(referencedIds: [])
        #expect(FileManager.default.fileExists(atPath: bCover.path))
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("legacy").path))
    }
}
