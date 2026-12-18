// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AVFoundation
import Foundation
import Testing
@testable import Luma

/// Start-latency policy: work that does not produce audio must not sit between a
/// selection and the engine start, and the first cushion depends on where audio renders.
@Suite("Playback start latency")
struct PlaybackStartupCushionTests {
    @Test func airPlayKeepsItsReceiverCushion() {
        #expect(PlaybackBufferPolicy.startupBuffer(isLimited: false, route: .airPlay) == 1.5)
        #expect(PlaybackBufferPolicy.startupBuffer(isLimited: true, route: .airPlay) == 2.5)
        // The legacy wireless flag still means the AirPlay cushion.
        #expect(PlaybackBufferPolicy.startupBuffer(isLimited: false, isWireless: true) == 1.5)
        #expect(PlaybackBufferPolicy.startupBuffer(isLimited: true, isWireless: true) == 2.5)
    }

    @Test func deviceOutputIsUnchanged() {
        #expect(PlaybackBufferPolicy.startupBuffer(isLimited: false, route: .device) == 0.35)
        #expect(PlaybackBufferPolicy.startupBuffer(isLimited: true, route: .device) == 1)
        #expect(PlaybackBufferPolicy.startupBuffer(isLimited: false)
            == PlaybackBufferPolicy.startupBuffer(isLimited: false, route: .device))
    }

    @Test func wirelessRoutesKeepTheLargerFirstCushion() {
        for limited in [false, true] {
            let airPlay = PlaybackBufferPolicy.startupBuffer(isLimited: limited, route: .airPlay)
            let bluetooth = PlaybackBufferPolicy.startupBuffer(isLimited: limited, route: .bluetooth)
            let device = PlaybackBufferPolicy.startupBuffer(isLimited: limited, route: .device)
            #expect(bluetooth == airPlay)
            #expect(bluetooth > device)
            #expect(!PlaybackBufferPolicy.canStartPromptly(bufferedAhead: bluetooth - 0.1, minimum: bluetooth))
            #expect(PlaybackBufferPolicy.canStartPromptly(bufferedAhead: bluetooth, minimum: bluetooth))
        }
    }

    @Test func routeClassificationPrefersAirPlay() {
        #expect(PlayerService.startupRoute(portTypes: [.airPlay]) == .airPlay)
        #expect(PlayerService.startupRoute(portTypes: [.bluetoothA2DP, .airPlay]) == .airPlay)
        #expect(PlayerService.startupRoute(portTypes: [.bluetoothA2DP]) == .bluetooth)
        #expect(PlayerService.startupRoute(portTypes: [.bluetoothLE]) == .bluetooth)
        #expect(PlayerService.startupRoute(portTypes: [.bluetoothHFP]) == .bluetooth)
        #expect(PlayerService.startupRoute(portTypes: [.builtInSpeaker]) == .device)
        #expect(PlayerService.startupRoute(portTypes: [.headphones]) == .device)
        #expect(PlayerService.startupRoute(portTypes: [.carAudio]) == .device)
        #expect(PlayerService.startupRoute(portTypes: []) == .device)
    }
}

@MainActor
@Suite("Playback start latency — transport", .serialized)
struct PlaybackStartTransportTests {
    @Test func quickSkipFinishesPlayHistoryWithoutAStatsEvent() async throws {
        let container = try AppContainer(inMemory: true, engine: FakePlaybackEngine())
        let service = try #require(container.playerService as? PlayerService)
        let server = ServerSnapshot(from: ServerConfig(displayName: "Latency", baseURL: "https://example.invalid", username: "latency"))
        container.serverState.activeServer = server
        await service.setPlayHistory(container.playHistoryStore)
        let outgoing = DisplayableSong(id: "outgoing", title: "Outgoing", duration: 180)

        await service.recordQuickSkipForTest(outgoing, serverId: server.id)

        let rows = await container.playHistoryStore.recent(serverId: server.id)
        #expect(rows.count == 1)
        #expect(rows.first?.song.id == "outgoing")
        #expect(rows.first?.state == .skipped)
        // Under 30 s: history occurrence finished, but no listening-stats event.
        let events = await container.statsService.recentEvents(limit: 10, serverId: server.id.uuidString)
        #expect(events.isEmpty)
    }

    @Test func newQueueEndsShuffleInTheSameCommitAsTheTrackFlip() async throws {
        let f = try PlaybackFixture()
        let state = f.container.playerState
        state.isShuffled = true
        state.originalQueueEndIndex = 3
        f.resolver.operation = { .downloaded(URL(fileURLWithPath: "/tmp/luma-latency-\(UUID().uuidString).flac")) }
        let next = DisplayableSong(id: "latency-next", title: "Next", duration: 200)

        try await f.player.play(tracks: [next], startIndex: 0)

        #expect(state.currentTrack?.id == "latency-next")
        #expect(state.queue.map(\.id) == ["latency-next"])
        #expect(!state.isShuffled)
        #expect(state.originalQueueEndIndex == nil)
        #expect(f.resolver.resolveCount == 1)
        await f.player.stop()
    }

    @Test func sameQueueSelectionKeepsShuffle() async throws {
        let f = try PlaybackFixture()
        let state = f.container.playerState
        let second = DisplayableSong(id: "latency-second", title: "Second", duration: 200)
        state.queue = [f.track, second]
        state.isShuffled = true
        f.resolver.operation = { .downloaded(URL(fileURLWithPath: "/tmp/luma-latency-\(UUID().uuidString).flac")) }

        try await f.player.play(tracks: [f.track, second], startIndex: 1)

        #expect(state.currentTrack?.id == "latency-second")
        #expect(state.currentIndex == 1)
        #expect(state.isShuffled)
        await f.player.stop()
    }
}

private extension PlayerService {
    func recordQuickSkipForTest(_ song: DisplayableSong, serverId: UUID) async {
        let start = Date().addingTimeInterval(-10)
        listeningSession.trackStart = start
        listeningSession.accumulatedSeconds = 10
        listeningSession.segmentStart = nil
        guard let playHistory else { return }
        await playHistory.recordStart(sessionID: listeningSession.id, serverId: serverId, song: song,
                                      playedTrackId: nil, playedAt: start)
        historyLoggedSessionID = listeningSession.id
        wasTrackCompletedNaturally = false
        await recordCurrentTrackPlayback(trigger: "user_skipped", overridingTrack: song)
        await historyWriteTask?.value
    }
}
