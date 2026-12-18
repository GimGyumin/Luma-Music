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
@testable import Luma

@Suite("Favorites and the starred snapshot", .serialized)
@MainActor
struct FavoritesSyncTests {
    @Test func staleFavoriteSnapshotCannotResurrectAnUnstarredSong() async throws {
        let model = try ModelContainer.luma(inMemory: true)
        let state = ServerState()
        let server = ServerSnapshot(from: ServerConfig(displayName: "Test", baseURL: "https://example.invalid", username: "test"))
        state.activeServer = server
        model.mainContext.insert(FavoriteRecord(itemType: .song, itemId: "track", starredDate: Date(), serverId: server.id))
        try model.mainContext.save()
        let library = SearchLibraryStub()
        library.mutationOperation = { _ in }
        var pending: CheckedContinuation<Starred2, any Error>?
        library.starredOperation = { try await withCheckedThrowingContinuation { pending = $0 } }
        let favorites = FavoritesService(libraryService: library, serverState: state, modelContainer: model,
            mediaIdentityService: MediaIdentityService(modelContainer: model))
        let sync = Task { try await favorites.syncFromServer() }
        try await waitUntil { pending != nil }
        try await favorites.unstar(itemType: .song, itemId: "track")
        pending?.resume(returning: try starredTrack())
        try await sync.value
        #expect(try ModelContext(model).fetchCount(FetchDescriptor<FavoriteRecord>()) == 0)
    }

    @Test func consecutiveFavoriteTapsReachTheServerInOrder() async throws {
        let model = try ModelContainer.luma(inMemory: true)
        let state = ServerState()
        state.activeServer = ServerSnapshot(from: ServerConfig(displayName: "Test", baseURL: "https://example.invalid", username: "test"))
        let library = SearchLibraryStub()
        var first: CheckedContinuation<Void, Never>?
        var calls: [Bool] = []
        library.mutationOperation = { starred in
            calls.append(starred)
            if calls.count == 1 { await withCheckedContinuation { first = $0 } }
        }
        let favorites = FavoritesService(libraryService: library, serverState: state, modelContainer: model,
            mediaIdentityService: MediaIdentityService(modelContainer: model))
        let star = Task { try await favorites.star(itemType: .song, itemId: "track") }
        try await waitUntil { first != nil }
        let unstar = Task { try await favorites.unstar(itemType: .song, itemId: "track") }
        first?.resume()
        try await star.value
        try await unstar.value
        #expect(calls == [true, false])
        #expect(try ModelContext(model).fetchCount(FetchDescriptor<FavoriteRecord>()) == 0)
    }

    @Test func unstarInvalidatesTheCachedServerSnapshot() async throws {
        let directory = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (model, server, transport, downloads, _) = try libraryServices(at: directory)
        let library = LibraryService(serverService: server, modelContainer: model, downloadService: downloads,
            statsService: StatsService(modelContainer: model))
        #expect(try await library.getStarred2().song?.count == 1)
        try await library.unstar(songIds: ["track"], albumIds: [], artistIds: [])
        #expect(try await library.getStarred2().song?.isEmpty == true)
        #expect(await transport.starred == false)
        await downloads.cancelAllDownloads()
    }

    @Test func staleStarredRequestCannotRepopulateCacheAfterUnstar() async throws {
        let directory = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (model, server, transport, downloads, _) = try libraryServices(at: directory)
        let library = LibraryService(serverService: server, modelContainer: model, downloadService: downloads,
            statsService: StatsService(modelContainer: model))
        await transport.holdNextStarred()
        let stale = Task { try await library.getStarred2() }
        try await waitUntil { await transport.isHeld }
        try await library.unstar(songIds: ["track"], albumIds: [], artistIds: [])
        await transport.release()
        await #expect(throws: CancellationError.self, performing: { try await stale.value })
        #expect(try await library.getStarred2().song?.isEmpty == true)
        await downloads.cancelAllDownloads()
    }
}
