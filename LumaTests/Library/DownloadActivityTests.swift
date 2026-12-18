// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import Luma

@Suite("Album download activity")
struct DownloadActivityTests {
    @Test func usesRealBytesAndWaitsForVerifiedCompletion() {
        var state = DownloadActivity(transfers: [
            "half": .init(received: 2_000, total: 4_000),
            "unknown": .init(received: 8_000, total: nil),
        ])
        let tracks = ["saved", "half", "unknown"]
        #expect(state.albumProgress(songIDs: tracks, completed: ["saved"]) == 0.5)
        state.transfers["half"] = .init(received: 4_000, total: 4_000)
        state.transfers["unknown"] = .init(received: 8_000, total: 8_000)
        #expect(state.albumProgress(songIDs: tracks, completed: ["saved"]) == 0.99)
        #expect(state.albumProgress(songIDs: tracks, completed: Set(tracks)) == 1)
        #expect(state.albumProgress(songIDs: [], completed: Set(tracks)) == 0)
    }

    @Test func snapshotsContainParallelTracksAndPendingWorkForANewObserver() async throws {
        let feed = DownloadActivityFeed()
        let server = UUID()
        let batch = feed.beginAlbum("album", server: server, pending: ["a", "b", "c"])
        let a = feed.begin("a", server: server)
        let b = feed.begin("b", server: server)
        feed.update("a", server: server, attempt: a, received: 400, total: 1_000)
        feed.update("b", server: server, attempt: b, received: 50, total: 100)

        var reader = feed.stream(for: server).makeAsyncIterator()
        let live = try #require(await reader.next())
        #expect(live.transfers["a"]?.fraction == 0.4)
        #expect(live.transfers["b"]?.fraction == 0.5)
        #expect(live.transfers["c"] == nil)
        #expect(live.pendingByAlbum["album"] == ["a", "b", "c"])

        feed.end("a", server: server, attempt: a)
        feed.dequeue("a", from: "album", server: server, attempt: batch)
        let failed = try #require(await reader.next())
        #expect(failed.transfers["a"] == nil)
        #expect(failed.transfers["b"]?.fraction == 0.5)
        #expect(failed.pendingByAlbum["album"] == ["b", "c"])

        feed.endAlbum("album", server: server, attempt: batch)
        #expect(await reader.next()?.pendingByAlbum["album"] == nil)
        var otherServer = feed.stream(for: UUID()).makeAsyncIterator()
        #expect(await otherServer.next()?.transfers.isEmpty == true)
    }

    @Test func lateCallbacksFromCancelledAttemptsCannotChangeTheirReplacement() async throws {
        let feed = DownloadActivityFeed()
        let server = UUID()
        let oldBatch = feed.beginAlbum("album", server: server, pending: ["old"])
        let old = feed.begin("same", server: server)
        let new = feed.begin("same", server: server)
        _ = feed.beginAlbum("album", server: server, pending: ["same"])
        feed.update("same", server: server, attempt: new, received: 1, total: 4)
        feed.restore("same", server: server, attempt: UUID(), received: 3, total: 4)
        feed.restore("restored", server: server, attempt: UUID(), received: 3, total: 4)
        feed.update("same", server: server, attempt: old, received: 4, total: 4)
        feed.end("same", server: server, attempt: old)
        feed.endAlbum("album", server: server, attempt: oldBatch)

        var reader = feed.stream(for: server).makeAsyncIterator()
        let live = try #require(await reader.next())
        #expect(live.transfers["same"]?.fraction == 0.25)
        #expect(live.transfers["restored"]?.fraction == 0.75)
        #expect(live.pendingByAlbum["album"] == ["same"])
    }
}
