// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import AVFoundation
import AudioStreaming
import SwiftData
import SwiftSonic
import Testing
@testable import Luma

@MainActor
@Suite("Startup deadlines and watchdogs", .serialized)
struct PlaybackStartupDeadlineTests {
    @Test func waitingClockCannotPublishAudiblePlayback() async throws {
        let f = try PlaybackFixture()
        f.engine.state = .bufferring
        f.engine.progress = 132.1
        f.container.playerState.playbackState = .buffering
        await f.player.publishEnginePlaybackConfirmation()
        #expect(f.container.playerState.playbackState == .buffering)
        f.engine.state = .playing
        await f.player.publishEnginePlaybackConfirmation()
        #expect(f.container.playerState.playbackState == .playing)
        await f.player.stop()
    }

    @Test(arguments: [PlaybackState.loading, .playing, .buffering, .recovering])
    func zeroClockStartupTimesOutWithoutSkippingTrack(phase: PlaybackState) async throws {
        let f = try PlaybackFixture()
        await f.player.installRemoteSource()
        await f.player.armUnresolvedSelection()
        f.engine.progress = 0
        f.container.playerState.position = 0
        f.container.playerState.playbackState = phase
        let context = await f.player.playbackContext
        let watchdog = await f.player.makePlaybackStartWatchdog(context: context, songID: f.track.id,
                                                                timeout: .milliseconds(20))
        await watchdog.value
        #expect(f.container.playerState.playbackState == .error(.timeout))
        #expect(f.container.playerState.currentTrack?.id == f.track.id)
        #expect(f.container.playerState.queue.map(\.id) == [f.track.id])
        #expect(f.engine.calls.contains(.stop))
        await f.player.stop()
    }

    @Test func startupDeadlinePreservesProgressAndUserPause() async throws {
        let f = try PlaybackFixture()
        await f.player.installRemoteSource()
        await f.player.armUnresolvedSelection()
        f.engine.progress = 1
        let context = await f.player.playbackContext
        let playing = await f.player.makePlaybackStartWatchdog(context: context, songID: f.track.id,
                                                              timeout: .milliseconds(20))
        await playing.value
        #expect(f.container.playerState.playbackState == .playing)
        f.engine.progress = 0
        f.container.playerState.playbackState = .paused
        let paused = await f.player.makePlaybackStartWatchdog(context: context, songID: f.track.id,
                                                             timeout: .milliseconds(20))
        await paused.value
        #expect(f.container.playerState.playbackState == .paused)
        // A newer transport command makes the old deadline inert, even on the same song.
        await f.player.beginSystemInterruption()
        f.container.playerState.playbackState = .loading
        let obsolete = await f.player.makePlaybackStartWatchdog(context: context, songID: f.track.id,
                                                               timeout: .milliseconds(20))
        await obsolete.value
        #expect(f.container.playerState.playbackState == .loading)
        await f.player.stop()
    }

    @Test func cancelledCallerWithLateSuccessfulResolverSettlesPendingSelection() async throws {
        let f = try PlaybackFixture()
        let held = HeldResult<MediaSource>()
        f.resolver.operation = { await held.value() }
        let request = Task { try await f.player.play(tracks: [f.track], startIndex: 0) }
        var started = held.starts.makeAsyncIterator()
        _ = await started.next()
        #expect(f.container.playerState.playbackState == .loading)
        request.cancel()
        held.finish(.stream(URL(string: "https://example.invalid/cancelled.flac")!, customHeaders: [:]))
        try await request.value
        #expect(f.container.playerState.playbackState == .paused)
        #expect(f.container.playerState.currentTrack?.id == f.track.id)
        #expect(!(await f.player.isTrackTransitionPending))
        await f.player.stop()
    }

    @Test func unresolvedSelectionTimesOutAndPreservesQueue() async throws {
        let f = try PlaybackFixture()
        await f.player.armUnresolvedSelection()
        f.container.playerState.playbackState = .loading
        let context = await f.player.playbackContext
        let request = await f.player.playbackRequestID
        let watchdog = await f.player.makePlaybackResolutionWatchdog(context: context, requestID: request, timeout: .milliseconds(30))
        await watchdog.value
        #expect(f.container.playerState.currentTrack?.id == f.track.id)
        #expect(f.container.playerState.queue.map(\.id) == [f.track.id])
        #expect(f.container.playerState.playbackState == .error(.timeout))
        #expect(!(await f.player.isTrackTransitionPending))
        await f.player.stop()
    }

    @Test func rejectedEarlySeekDoesNotInvalidatePendingPlay() async throws {
        let f = try PlaybackFixture()
        await f.player.armUnresolvedSelection()
        f.container.playerState.playbackState = .loading
        let context = await f.player.playbackContext
        await f.player.seek(to: 120)
        #expect(await f.player.playbackContext == context)
        #expect(f.container.playerState.pendingSeekPosition == nil)
        await f.player.stop()
    }

    @Test func resolutionWatchdogCannotOverwritePauseOrNewRequest() async throws {
        let f = try PlaybackFixture()
        await f.player.armUnresolvedSelection()
        let context = await f.player.playbackContext
        let request = await f.player.playbackRequestID
        let watchdog = await f.player.makePlaybackResolutionWatchdog(context: context, requestID: request, timeout: .milliseconds(50))
        await f.player.pause()
        await watchdog.value
        #expect(f.container.playerState.playbackState == .paused)
        await f.player.stop()
    }

    @Test func failedStallRefreshTerminatesAndRetainsPosition() async throws {
        let f = try PlaybackFixture()
        await f.player.installRemoteSource()
        await f.player.recoverFromStalledStream()
        #expect(f.resolver.resolveCount == 1)
        if case .error = f.container.playerState.playbackState {} else { Issue.record("failed refresh must terminate") }
        #expect(f.container.playerState.position == 60)
        #expect(await f.player.progressTask == nil)
        await f.player.stop()
    }

    @Test func stalledLocalRecoveryAcceptsAnEstablishedClockButNotPausedIntent() {
        #expect(PlayerService.shouldRecoverFromLocalMedia(phase: .stalled, trackMatches: true,
            playbackState: .buffering, engineProgress: 60, sourceIsLocal: false, transitionPending: false))
        #expect(!PlayerService.shouldRecoverFromLocalMedia(phase: .acquiring, trackMatches: true,
            playbackState: .buffering, engineProgress: 60, sourceIsLocal: false, transitionPending: false))
        for phase in [PlaybackState.paused, .idle, .error(.timeout)] {
            #expect(!PlayerService.shouldRecoverFromLocalMedia(phase: .stalled, trackMatches: true,
                playbackState: phase, engineProgress: 60, sourceIsLocal: false, transitionPending: false))
        }
    }
}
