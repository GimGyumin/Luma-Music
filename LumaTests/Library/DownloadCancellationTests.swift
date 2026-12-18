// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import SwiftSonic
import Testing
@testable import Luma

@Suite("Download cancellation and batching", .serialized)
@MainActor
struct DownloadCancellationTests {
    @Test func cancelledDownloadCleanupCannotUntrackItsReplacement() async throws {
        let directory = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (_, server, _, downloads, _) = try libraryServices(at: directory)
        let sid = try #require(server.state.activeServer?.id)
        var first: CheckedContinuation<ServerCredentials, any Error>?
        var second: CheckedContinuation<ServerCredentials, any Error>?
        var calls = 0
        server.credentialsOperation = {
            calls += 1
            return try await withCheckedThrowingContinuation { if calls == 1 { first = $0 } else { second = $0 } }
        }
        let song = try #require(starredTrack().song?.first)
        let old = Task { try await downloads.download(song: song, serverId: sid) }
        try await waitUntil { first != nil }
        await downloads.cancelDownload(songId: song.id, serverId: sid)
        let replacement = Task { try await downloads.download(song: song, serverId: sid) }
        try await waitUntil { second != nil }
        first?.resume(throwing: URLError(.cancelled))
        _ = await old.result
        #expect(await downloads.isDownloading(songId: song.id, serverId: sid))
        replacement.cancel()
        second?.resume(throwing: URLError(.cancelled))
        _ = await replacement.result
        #expect(await downloads.isDownloading(songId: song.id, serverId: sid) == false)
        await downloads.cancelAllDownloads()
    }

    @Test func aRepairBatchCapturedBeforeCancelCannotStartAfterCancel() async throws {
        let directory = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (_, server, _, downloads, _) = try libraryServices(at: directory)
        let sid = try #require(server.state.activeServer?.id)
        let generation = await downloads.currentDownloadGeneration()
        var calls = 0
        server.credentialsOperation = { calls += 1; throw URLError(.unknown) }
        await downloads.cancelAllDownloads()
        await #expect(throws: CancellationError.self) {
            _ = try await downloads.downloadSongs(try starredTrack().song ?? [], serverId: sid, generation: generation)
        }
        #expect(calls == 0)
    }

    @Test func reducingThePowerBudgetDrainsWorkBeforeSubmittingAnotherSong() async throws {
        let cool = PerformanceBudget.make(thermalPressure: .nominal, isLowPowerMode: false,
            isAppActive: true, reduceMotion: false, isMemoryPressured: false, liquidGlassOverride: false)
        let hot = PerformanceBudget.make(thermalPressure: .serious, isLowPowerMode: true,
            isAppActive: true, reduceMotion: false, isMemoryPressured: false, liquidGlassOverride: false)
        let budget = PerformanceBudgetStore(cool)
        let probe = BatchProbe()
        let batch = Task {
            try await DownloadBatchRunner.run(Array(0..<5), maximumConcurrent: {
                budget.load().maximumConcurrentDownloads
            }) { id in await probe.perform(id) }
        }
        try await waitUntil { await probe.started.count == 3 }
        budget.store(hot)
        await probe.finish(0)
        await probe.finish(1)
        #expect(await probe.started.count == 3)
        await probe.finish(2)
        try await waitUntil { await probe.started.count == 4 }
        #expect(await probe.maximumActive == 3)
        #expect(await probe.active == 1)
        await probe.finish(3)
        try await waitUntil { await probe.started.count == 5 }
        #expect(await probe.active == 1)
        await probe.finish(4)
        #expect(try await batch.value == 5)
    }

    @Test(arguments: [false, true])
    func batchCancellationNeverSubmitsTheRemainingSongs(individual: Bool) async throws {
        let directory = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (_, server, _, downloads, _) = try libraryServices(at: directory)
        let sid = try #require(server.state.activeServer?.id)
        let initial = LumaPerformance.budget.maximumConcurrentDownloads
        var calls = 0
        server.credentialsOperation = {
            calls += 1
            try await Task.sleep(for: .seconds(30))
            throw URLError(.notConnectedToInternet)
        }
        let songs = (0..<8).map { DisplayableSong(id: "batch-\($0)", title: "Batch").asSong() }
        let album = AlbumID3(id: "album", name: "Album", songCount: 8, duration: 480, song: songs)
        let batch = Task { try await downloads.download(album: album, serverId: sid) }
        try await waitUntil { calls == initial }
        if individual { await downloads.cancelAlbumDownload(albumId: album.id, serverId: sid) }
        else { await downloads.cancelAllDownloads() }
        await #expect(throws: CancellationError.self, performing: { try await batch.value })
        #expect(calls == initial)
        #expect(await downloads.isDownloadingAlbum(album.id) == false)
        await downloads.cancelAllDownloads()
    }
}

private actor BatchProbe {
    private var pending: [Int: CheckedContinuation<Bool, Never>] = [:]
    private(set) var started: [Int] = []
    private(set) var maximumActive = 0
    var active: Int { pending.count }
    func perform(_ id: Int) async -> Bool {
        await withCheckedContinuation {
            pending[id] = $0
            started.append(id)
            maximumActive = max(maximumActive, pending.count)
        }
    }
    func finish(_ id: Int) { pending.removeValue(forKey: id)?.resume(returning: true) }
}
