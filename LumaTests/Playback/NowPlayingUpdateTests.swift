// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import Luma

@Suite("Now Playing updates", .serialized)
struct NowPlayingUpdateTests {
    @Test @MainActor func progressTimerDoesNotRepublishSystemMetadataButEventsStillDo() async throws {
        let f = try PlaybackFixture()
        let spy = NowPlayingSpy()
        await f.player.setNowPlayingService(spy)
        await f.player.suppressServerCapabilityProbe()
        for second in stride(from: 0, through: 120, by: 5) {
            await f.player.periodicNowPlayingPush(elapsed: Double(second))
        }
        #expect(spy.positions == 0)
        #expect(spy.updates.isEmpty)
        await f.player.pushPositionSnapshot(rate: 0)
        await f.player.pushPositionSnapshot(rate: 1)
        #expect(spy.updates.map(\.playbackRate) == [0, 1])
        await f.player.stop()
    }
}

@MainActor private final class NowPlayingSpy: NowPlayingServiceProtocol {
    var positions = 0
    var updates: [NowPlayingSnapshot] = []
    func start() async {}
    func stop() async {}
    func clearArtworkCache() async {}
    func update(with snapshot: NowPlayingSnapshot) async { updates.append(snapshot) }
    func pushPosition(elapsed: TimeInterval, rate: Float, duration: TimeInterval) async { positions += 1 }
    func setISRC(_ isrc: String) async {}
    func setPlaybackRate(_ rate: Float) async {}
    func clearISRC() async {}
    func publishTrackChange(_ snapshot: NowPlayingSnapshot) async { updates.append(snapshot) }
    func reassertRemoteCommands() async {}
}

private extension PlayerService {
    func suppressServerCapabilityProbe() { playbackReportSupported = false }
}
