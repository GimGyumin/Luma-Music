// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AVFAudio
import Foundation
import Testing
@testable import Luma

@Suite("Audio interruptions")
struct AudioInterruptionStateTests {
    private let start = Date(timeIntervalSince1970: 1_000)

    /// An interruption of playing audio, up to the engine pause when `paused` is true.
    private func interrupted(routeLost: Bool = false, paused: Bool = true) -> AudioInterruptionState {
        var state = AudioInterruptionState()
        state.begin(routeLost: routeLost)
        #expect(state.hold(now: start) == .pauseAfterGrace)
        if paused { state.markPaused() }
        return state
    }

    @Test func aCallResumesWhenTheSystemAsks() {
        var state = interrupted()
        #expect(state.end(shouldResume: true) == .resume)
        #expect(!state.isActive)
        #expect(state.holdsPlayback, "held until the caller has resumed")
        state.releasePlayback()
        #expect(!state.holdsPlayback)
    }

    @Test func otherMediaLeavesPlaybackPaused() {
        var state = interrupted()
        #expect(state.end(shouldResume: false) == .stayPaused(pausesNow: false, routeLost: false))
    }

    @Test func anEndInsideTheGracePeriodStillPauses() {
        var state = interrupted(paused: false)
        #expect(state.end(shouldResume: false) == .stayPaused(pausesNow: true, routeLost: false))
    }

    @Test func aLostOutputNeverResumes() {
        var state = interrupted(routeLost: true)
        #expect(state.end(shouldResume: true) == .stayPaused(pausesNow: false, routeLost: true))
    }

    @Test func nothingPlayingMeansNothingToPauseOrResume() {
        var state = AudioInterruptionState()
        state.begin(routeLost: false)
        #expect(state.end(shouldResume: true) == .stayPaused(pausesNow: false, routeLost: false))
    }

    @Test func anEndWithoutABeginningIsIgnored() {
        var state = AudioInterruptionState()
        #expect(state.end(shouldResume: true) == nil)
        state = interrupted()
        state.reset()
        #expect(state.end(shouldResume: true) == nil, "stop or an explicit play already settled it")
    }

    // MARK: - Screenshots

    @Test func aScreenshotBeforeTheInterruptionKeepsTheEngineRunning() {
        var state = AudioInterruptionState()
        let noted = state.noteScreenshot(now: start)
        #expect(!noted, "a screenshot alone has nothing to resume")
        state.begin(routeLost: false)
        #expect(state.hold(now: start.addingTimeInterval(1)) == .keepRunning)
        #expect(state.end(shouldResume: false) == .resume)
        #expect(!state.awaitsScreenshotResume)
    }

    @Test func aScreenshotDuringTheGracePeriodCancelsThePause() {
        var state = interrupted(paused: false)
        let noted = state.noteScreenshot(now: start)
        #expect(noted)
        #expect(state.awaitsScreenshotResume)
        #expect(state.end(shouldResume: false) == .resume)
    }

    @Test func anOldScreenshotDoesNotSoftenACall() {
        var state = AudioInterruptionState()
        _ = state.noteScreenshot(now: start)
        state.begin(routeLost: false)
        #expect(state.hold(now: start.addingTimeInterval(2)) == .pauseAfterGrace)
    }

    @Test func aLostOutputBeatsAScreenshot() {
        var state = interrupted(paused: false)
        _ = state.noteScreenshot(now: start)
        state.begin(routeLost: true)
        #expect(!state.awaitsScreenshotResume, "otherwise the scheduled pause would be skipped")
        #expect(state.hold(now: start) == .pauseAfterGrace)
        let noted = state.noteScreenshot(now: start)
        #expect(!noted)
    }

    @Test func aPauseByTheListenerSurvivesTheEnd() {
        var state = interrupted()
        state.listenerPaused()
        #expect(state.isActive, "the call is still running")
        #expect(state.end(shouldResume: true) == .stayPaused(pausesNow: false, routeLost: false))
    }
}

@Suite("Audio route coordinator")
struct AudioRouteCoordinatorTests {
    @Test(arguments: [
        (nil, nil, nil), (44_100, nil, 44_100), (96_000, 44_100, 96_000),
        (44_100, 44_100, nil), (0, nil, nil), (.nan, nil, nil), (.infinity, nil, nil)
    ] as [(Double?, Double?, Double?)])
    func onlyAUsableNewRateIsRequested(preferred: Double?, last: Double?, expected: Double?) {
        #expect(AudioRouteCoordinator.sampleRateToRequest(preferred, lastRequested: last) == expected)
    }

    @Test func metadataIsRestatedAtMostEveryThreeSeconds() {
        let route = AudioRouteCoordinator()
        let start = Date(timeIntervalSince1970: 1_000)
        #expect(route.claimMetadataRefresh(now: start))
        #expect(!route.claimMetadataRefresh(now: start.addingTimeInterval(2.9)))
        #expect(route.claimMetadataRefresh(now: start.addingTimeInterval(3)))
    }

    @Test func theScheduledPauseRunsAfterTheGracePeriod() async {
        let route = AudioRouteCoordinator()
        await withCheckedContinuation { continuation in
            route.schedulePause { continuation.resume() }
        }
    }

    @Test func settlingTheInterruptionDropsTheScheduledPause() async throws {
        let route = AudioRouteCoordinator()
        route.interruption.begin(routeLost: false)
        try await confirmation(expectedCount: 0) { paused in
            route.schedulePause { paused() }
            route.resetInterruption()
            try await Task.sleep(for: AudioInterruptionState.pauseGrace * 2)
        }
        #expect(!route.interruption.isActive)
    }
}
