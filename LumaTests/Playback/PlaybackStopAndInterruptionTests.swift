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
@Suite("Stop and interruption invalidate late work", .serialized)
struct PlaybackStopAndInterruptionTests {
    @Test func terminalFailureClosesTheListeningSegmentAndRejectsLateConfirmation() async throws {
        let f = try PlaybackFixture()
        await f.player.armSegmentAndTasks()
        let context = await f.player.playbackContext
        await f.player.finishPlaybackFailure(.timeout, context: context, position: 60)
        let seconds = await f.player.listeningSession.accumulatedSeconds
        #expect(seconds >= 10 && seconds < 11)
        #expect(await f.player.listeningSession.segmentStart == nil)
        #expect(await f.player.progressTask == nil)
        #expect(await f.player.playbackAcquisitionTask == nil)
        #expect(await f.player.cacheDownloadTask == nil)
        await f.player.finishPlaybackFailure(.timeout, context: context, position: 0)
        await f.player.publishEnginePlaybackConfirmation()
        #expect(await f.player.listeningSession.accumulatedSeconds == seconds)
        #expect(f.container.playerState.position == 60)
        if case .error = f.container.playerState.playbackState {} else { Issue.record("terminal error was overwritten") }
        await f.player.stop()
    }

    @Test func oldPresentationCannotCommitAfterPause() async throws {
        let f = try PlaybackFixture()
        let context = await f.player.playbackContext
        await f.player.pause()
        let committed = await f.player.commitPresentation(context) { state in
            state.playbackState = .playing
            return true
        }
        #expect(!committed)
        #expect(f.container.playerState.playbackState == .paused)
        await f.player.stop()
    }

    @Test func interruptionInvalidatesAResolverThatIgnoresCancellation() async throws {
        let f = try PlaybackFixture()
        let held = HeldResult<MediaSource>()
        f.resolver.operation = { await held.value() }
        var starts = held.starts.makeAsyncIterator()
        let pending = Task { try await f.player.play(tracks: [f.track], startIndex: 0) }
        _ = await starts.next()
        await f.player.beginSystemInterruption()
        held.finish(.downloaded(URL(fileURLWithPath: "/tmp/late-interruption.mp3")))
        try await pending.value
        #expect(!f.player.systemEngine.hasCurrentItem)
        #expect(!f.engine.calls.contains { if case .play = $0 { return true }; return false })
        #expect(await f.player.transport.interrupted)
        await f.player.stop()
    }

    @Test func lateSmartShuffleDoesNotUndoStop() async throws {
        let f = try PlaybackFixture()
        let held = HeldResult<[DisplayableSong]>()
        f.library.smartShuffleOperation = { await held.value() }
        var starts = held.starts.makeAsyncIterator()
        let pending = Task { try await f.player.playSmartShuffle() }
        _ = await starts.next()
        await f.player.stop()
        held.finish([f.track])
        try await pending.value
        #expect(f.resolver.resolveCount == 0)
        #expect(f.container.playerState.playbackState == .idle)
        #expect(!f.container.playerState.isSmartShuffleActive)
    }
}
