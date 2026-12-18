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


@Suite("Next track preparation", .serialized)
@MainActor
struct NextTrackPreparationTests: AccountScopedSuite {
    @Test func playbackConfirmationPreparesNextWithoutTheOldPollingDelay() async throws {
        let engine = FakePlaybackEngine()
        let container = try AppContainer(inMemory: true, engine: engine)
        let player = try #require(container.playerService as? PlayerService)
        let sid = account("local").id
        let config = ServerConfig(id: sid, displayName: "Local", baseURL: "https://local.example.invalid", username: "test")
        container.serverState.activeServer = ServerSnapshot(from: config)
        let first = DisplayableSong(id: "first", title: "First", duration: 180)
        let next = DisplayableSong(id: "next", title: "Next", duration: 180)
        let firstURL = try await container.cacheService.store(data: Data("ID3 current fixture audio".utf8), forSongId: "first", serverId: sid, mimeType: "audio/mpeg")
        let url = try await container.cacheService.store(data: Data("ID3 next fixture audio".utf8), forSongId: "next", serverId: sid, mimeType: "audio/mpeg")
        await player.installLocalGaplessFixture(firstURL)
        container.playerState.queue = [first, next]
        container.playerState.currentIndex = 0
        container.playerState.currentTrack = first
        container.playerState.repeatMode = .off
        container.playerState.playbackState = .loading
        engine.state = .bufferring
        await player.ensureGaplessPreparation()
        #expect(await player.gaplessPreparationTask == nil)
        engine.state = .playing
        let start = ContinuousClock.now
        await player.publishEnginePlaybackConfirmation()
        try await waitUntil { engine.calls.contains(.queue(url, [:])) }
        #expect(start.duration(to: .now) < .seconds(1))
        #expect(container.playerState.playbackState == .playing)
        container.playerState.duration = 180
        container.playerState.position = 175
        await player.enableCrossfadeForPrefetch()
        await player.checkPrefetchThreshold()
        #expect(await player.isCrossfadePrefetchScheduled == false, "An armed gapless stream must not launch a second full-file transfer")
        await player.stop()
        await container.cacheService.invalidate(songId: "first", serverId: sid)
        await container.cacheService.invalidate(songId: "next", serverId: sid)
    }

    @Test func aFinishedPrefetchReleasesTheInFlightSlot() async throws {
        // Prefetch deliberately stands down on a wireless route; this test needs the same
        // built-in-output environment the prefetch is allowed to run in.
        guard !PlayerService.isWirelessSystemRouteActive() else { return }
        let engine = FakePlaybackEngine()
        let container = try AppContainer(inMemory: true, engine: engine)
        let player = try #require(container.playerService as? PlayerService)
        let sid = account("prefetch").id
        container.serverState.activeServer = ServerSnapshot(from: ServerConfig(
            id: sid, displayName: "Prefetch", baseURL: "https://prefetch.example.invalid", username: "test"
        ))
        let first = DisplayableSong(id: "prefetch-first", title: "First", duration: 180)
        let next = DisplayableSong(id: "prefetch-next", title: "Next", duration: 180)
        container.playerState.queue = [first, next]
        container.playerState.currentIndex = 0
        container.playerState.currentTrack = first
        container.playerState.playbackState = .playing
        container.playerState.duration = 180
        container.playerState.position = 175
        let automaticDownloadsKey = PlayerService.automaticDownloadUserDefaultsKey
        let previousAutomaticDownloads = UserDefaults.standard.object(forKey: automaticDownloadsKey)
        UserDefaults.standard.removeObject(forKey: automaticDownloadsKey)
        defer {
            if let previousAutomaticDownloads {
                UserDefaults.standard.set(previousAutomaticDownloads, forKey: automaticDownloadsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: automaticDownloadsKey)
            }
        }

        await player.enableCrossfadeForPrefetch()
        await player.checkPrefetchThreshold()
        // Automatic streaming cache is off, so the task exits at its first guard without a
        // network request. The completion path is exactly what the regression is about.
        #expect(await player.isCrossfadePrefetchScheduled)
        try await waitUntil { await !player.isCrossfadePrefetchTransferring }
    }
}

private extension PlayerService {
    func installLocalGaplessFixture(_ url: URL) { currentSource = .cached(url) }
    func enableCrossfadeForPrefetch() {
        crossfadeConfig = CrossfadeConfig(duration: 8, disableForGapless: true)
    }
}
