// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AudioStreaming
import Foundation
import SwiftSonic
import Testing
@testable import Luma

/// The unit suite `ResumePlaybackStateTests` checks what the UI publishes while a resume has to
/// reopen the stream. These checks need the real AVPlayer to take the source.
extension DeviceTests {
    @Test func resumeThatReopensTheStreamHandsTheSourceToAnEngine() async throws {
        let engine = FakePlaybackEngine()
        let container = try AppContainer(inMemory: true, engine: engine)
        let service = try #require(container.playerService as? PlayerService)
        container.playerState.currentTrack = DisplayableSong(from: Song(id: "reopen", title: "Reopen", duration: 180))
        container.playerState.playbackState = .loading
        await service.installSourceForHandoff(.cached(URL(fileURLWithPath: "/dev/null")))
        service.systemEngine.eventHandler = nil

        await service.resume()
        await service.stopProgressTimer()
        await service.stopPositionSaveTimer()

        // A cached source always takes the AVPlayer path, which cannot keep a `/dev/null` item
        // alive, so `hasCurrentItem` is a race. `resume()` installs the engine synchronously
        // and marks the native path active, which is the durable proof of the hand-off.
        let nativeHandoff = await service.systemPlayback.isActive
        var handedOff = nativeHandoff
        if !handedOff {
            handedOff = try await eventually(within: 2) {
                service.systemEngine.hasCurrentItem || engine.calls.contains { if case .play = $0 { return true }; return false }
            }
        }
        #expect(handedOff)
        await service.stop()
    }

    @Test func aLongPauseWhoseEngineLostItsClockHandsTheSourceToAnEngine() async throws {
        let engine = FakePlaybackEngine()
        engine.state = .paused
        engine.progress = 0
        let container = try AppContainer(inMemory: true, engine: engine)
        let service = try #require(container.playerService as? PlayerService)
        container.playerState.currentTrack = DisplayableSong(from: Song(id: "suspended", title: "Suspended", duration: 240))
        container.playerState.playbackState = .paused
        container.playerState.position = 120
        await service.installSourceForHandoff(.cached(URL(fileURLWithPath: "/dev/null")))
        service.systemEngine.eventHandler = nil

        await service.resume()
        let handedOff = try await eventually(within: 2) {
            service.systemEngine.hasCurrentItem || engine.calls.contains { if case .play = $0 { return true }; return false }
        }
        #expect(handedOff)
        await service.stopProgressTimer()
        await service.stopPositionSaveTimer()
        await service.stop()
    }
}

private extension PlayerService {
    func installSourceForHandoff(_ source: MediaSource) { currentSource = source }
}
