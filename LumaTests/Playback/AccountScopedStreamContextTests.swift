// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import SwiftData
import SwiftSonic
import AudioStreaming
import Testing
@testable import Luma


@Suite("Stream and favourite requests stay inside their account", .serialized)
@MainActor
struct AccountScopedStreamContextTests: AccountScopedSuite {
    @Test func positionStartReplacesAJellyfinTranscodeWithARequestThatCanSeek() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let resolver = MediaResolver(downloadService: f.downloads,
            cacheService: CacheService(modelContainer: f.model, cacheDirectory: f.root.appendingPathComponent("cache")),
            serverService: f.server, serverState: f.server.state, streamingSettings: isolatedSettings())
        let server = try #require(f.server.state.activeServer?.id)
        let url = try #require(URL(string: "https://a.example.invalid/jellyfin/Audio/abc/universal?Static=false&AudioCodec=flac"))
        let source = MediaSource.stream(url, customHeaders: [:], jellyfin: JellyfinPlaybackContext(
            itemID: "abc", mediaSourceID: nil, playSessionID: "session", playMethod: .transcode, route: .universal))

        let replacement = try #require(try await resolver.positionableSource(
            replacing: source, songID: "track", serverID: server))

        #expect(!replacement.isUnpositionableJellyfinStream)
        #expect(replacement.url.path.hasSuffix("/rest/stream.view"))
        #expect(replacement.url.query?.contains("format=raw") == true)
        #expect(replacement.customHeaders == ["X-Account": "a"])
        #expect(replacement.jellyfinPlaybackContext?.playSessionID == "session")
        #expect(replacement.jellyfinPlaybackContext?.playMethod == .directPlay)
        #expect(try await resolver.positionableSource(replacing: replacement, songID: "track", serverID: server) == nil)
    }

    @Test(arguments: [false, true])
    func streamContextRejectsHeadersFromAnAccountSwitch(switchBack: Bool) async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let original = try #require(f.server.state.activeServer)
        var pending: CheckedContinuation<ServerCredentials, any Error>?
        f.server.credentialsOperation = { try await withCheckedThrowingContinuation { pending = $0 } }
        let resolver = MediaResolver(downloadService: f.downloads,
            cacheService: CacheService(modelContainer: f.model, cacheDirectory: f.root.appendingPathComponent("cache")),
            serverService: f.server, serverState: f.server.state, streamingSettings: isolatedSettings())
        let request = Task { try await resolver.resolve(songId: "track", serverId: original.id, song: nil) }
        try await waitUntil { pending != nil }
        f.server.state.activeServer = account("b")
        f.server.musicClient = client("b", transport: f.transport)
        if switchBack { f.server.state.activeServer = original }
        pending?.resume(returning: ServerCredentials(password: "b", customHeaders: ["X-Account": "b"]))
        await #expect(throws: CancellationError.self) { try await request.value }
    }

    @Test func stableStreamContextRetainsTheMatchingURLAndHeaders() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let resolver = MediaResolver(downloadService: f.downloads,
            cacheService: CacheService(modelContainer: f.model, cacheDirectory: f.root.appendingPathComponent("cache")),
            serverService: f.server, serverState: f.server.state, streamingSettings: isolatedSettings())
        let source = try await resolver.resolve(songId: "track", serverId: try #require(f.server.state.activeServer?.id), song: nil)
        #expect(source.url.host == "a.example.invalid")
        #expect(source.customHeaders == ["X-Account": "a"])
    }

    @Test func productionClientConstructionNeverJoinsAnotherAccountsFlight() async throws {
        let model = try ModelContainer.luma(inMemory: true)
        let state = ServerState()
        let a = account("a"), b = account("b")
        let keychain = MockKeychain()
        for server in [a, b] {
            try await keychain.store(ServerCredentials(password: server.username, customHeaders: ["X-Account": server.username]),
                forKey: ServerCredentials.keychainKey(for: server.id))
        }
        var pending: CheckedContinuation<Void, Never>?
        keychain.retrieveOperation = { key in
            if key == ServerCredentials.keychainKey(for: a.id) { await withCheckedContinuation { pending = $0 } }
        }
        let service = ServerService(state: state, keychain: keychain, modelContainer: model, cacheService: MockCacheService())
        state.activeServer = a
        let first = Task { try await service.makeSwiftSonicClient() }
        try await waitUntil { pending != nil }
        state.activeServer = b
        let context = try await service.requestContext(serverID: b.id)
        #expect(context.client.streamURL(id: "track")?.host == "b.example.invalid")
        #expect(context.credentials.customHeaders == ["X-Account": "b"])
        pending?.resume()
        await #expect(throws: CancellationError.self) { try await first.value }
    }

    @Test(arguments: [false, true])
    func favoriteRollbackOnlyRestoresWithinTheOriginalSession(logout: Bool) async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let sid = try #require(f.server.state.activeServer?.id)
        f.model.mainContext.insert(FavoriteRecord(itemType: .song, itemId: "track", starredDate: Date(), serverId: sid))
        try f.model.mainContext.save()
        let library = SearchLibraryStub()
        var pending: CheckedContinuation<Void, any Error>?
        library.mutationOperation = { _ in try await withCheckedThrowingContinuation { pending = $0 } }
        let favorites = FavoritesService(libraryService: library, serverState: f.server.state, modelContainer: f.model,
            mediaIdentityService: MediaIdentityService(modelContainer: f.model))
        let request = Task { try await favorites.unstar(itemType: .song, itemId: "track") }
        try await waitUntil { pending != nil }
        if logout {
            f.server.state.isSigningOut = true
            f.server.state.activeServer = nil
            for row in try f.model.mainContext.fetch(FetchDescriptor<FavoriteRecord>()) { f.model.mainContext.delete(row) }
            try f.model.mainContext.save()
        }
        pending?.resume(throwing: URLError(.cannotConnectToHost))
        if logout { await #expect(throws: CancellationError.self) { try await request.value } }
        else { await #expect(throws: URLError.self) { try await request.value } }
        #expect(try ModelContext(f.model).fetchCount(FetchDescriptor<FavoriteRecord>()) == (logout ? 0 : 1))
    }
}
