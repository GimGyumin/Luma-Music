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
@Suite("Track ends never skip the selected song", .serialized)
struct PlaybackSelectionIntegrityTests {
    @Test func truncatedOriginalStreamDoesNotSkipTheSelectedAlbumTrack() async throws {
        let f = try PlaybackFixture()
        await f.player.installRemoteSource()
        f.container.playerState.queue = [f.track, DisplayableSong(id: "next", title: "Next", duration: 180)]
        f.engine.progress = 0.5
        f.container.playerState.position = 0.5
        await f.player.handleEndOfTrack(engineConfirmed: true, finishedProgress: 0.5)
        #expect(f.container.playerState.currentTrack?.id == f.track.id)
        #expect(f.container.playerState.currentIndex == 0)
        #expect(await f.player.systemPlayback.recoveredCurrentStall)
        await f.player.stop()
    }

    @Test func outgoingEOFDoesNotAdvanceWhileAlbumSelectionIsPending() async throws {
        let f = try PlaybackFixture()
        let next = DisplayableSong(id: "next", title: "Next", duration: 180)
        f.container.playerState.queue = [f.track, next]
        f.engine.progress = 180
        f.container.playerState.position = 180
        await f.player.reservePendingSelection()
        await f.player.handleEndOfTrack(engineConfirmed: true)
        #expect(f.resolver.resolveCount == 0)
        #expect(f.container.playerState.currentTrack?.id == f.track.id)
        #expect(f.container.playerState.currentIndex == 0)
        await f.player.stop()
    }

    @Test func unsuccessfulQueuedHandoffReusesResolvedNextSource() async throws {
        let f = try PlaybackFixture()
        let next = DisplayableSong(id: "prepared-next", title: "Prepared", duration: 180)
        f.container.playerState.queue = [f.track, next]
        f.container.playerState.currentIndex = 0
        f.container.playerState.position = 180
        f.engine.progress = 180
        // A local fixture keeps this test about source reuse: a remote `example.invalid` URL made
        // AVPlayer's asynchronous DNS failure race the assertion and re-resolve intermittently.
        let preparedURL = LumaTestResources.fixture("Fixtures/SilentMP3.mp3", sourceFile: #filePath)
        let source = MediaSource.downloaded(preparedURL)
        await f.player.armPreparedNext(next, source: source)
        // The fake engine never selects its queue entry, exercising the grace-window fallback.
        await f.player.handleEndOfTrack(engineConfirmed: true)
        #expect(f.resolver.resolveCount == 0)
        #expect(f.container.playerState.currentTrack?.id == next.id)
        #expect(f.container.playerState.currentIndex == 1)
        await f.player.stop()
    }

    @Test func failedCachedSourceIsReplacedOnceAndDoesNotSkipSelection() async throws {
        let f = try PlaybackFixture()
        let remote = MediaSource.stream(URL(string: "https://example.invalid/recovered.flac")!, customHeaders: [:])
        f.resolver.operation = { remote }
        await f.player.armFailedCache()
        f.engine.progress = 0
        f.container.playerState.position = 0
        let context = await f.player.playbackContext
        #expect(await f.player.recoverFailedCachedPlayback(context: context))
        #expect(f.resolver.resolveCount == 1)
        #expect(f.container.playerState.currentTrack?.id == f.track.id)
        #expect(f.container.playerState.queue.map(\.id) == [f.track.id])
        #expect(!(await f.player.recoverFailedCachedPlayback(context: context)))
        #expect(f.resolver.resolveCount == 1)
        await f.player.stop()
    }

    @Test func truncatedCachedEOFRecoversTheSameTrackInsteadOfAdvancing() async throws {
        let f = try PlaybackFixture()
        f.resolver.operation = { .stream(URL(string: "https://example.invalid/original.flac")!, customHeaders: [:]) }
        await f.player.armFailedCache()
        f.engine.progress = 12
        f.container.playerState.position = 12
        await f.player.handleEndOfTrack(engineConfirmed: true, finishedProgress: 12)
        #expect(f.resolver.resolveCount == 1)
        #expect(f.container.playerState.currentTrack?.id == f.track.id)
        #expect(f.container.playerState.currentIndex == 0)
        #expect(f.container.playerState.position >= 12)
        await f.player.stop()
    }

    @Test func cachedEOFUsesParsedDurationWhenCatalogDurationIsWrong() async throws {
        let f = try PlaybackFixture()
        await f.player.armFailedCache()
        f.engine.progress = 12
        f.engine.duration = 12
        f.container.playerState.position = 12
        f.container.playerState.repeatMode = .off
        f.container.playerState.isAutoExtendEnabled = false
        await f.player.handleEndOfTrack(engineConfirmed: true, finishedProgress: 12)
        #expect(f.resolver.resolveCount == 0)
        #expect(f.container.playerState.playbackState == .paused)
        await f.player.stop()
    }

    @Test func duplicateSongAtAnotherQueueIndexIsASelection() async throws {
        let f = try PlaybackFixture()
        f.container.playerState.queue = [f.track, f.track]
        await f.player.armProgressTask()
        await #expect(throws: URLError.self) {
            try await f.player.play(tracks: [f.track, f.track], startIndex: 1)
        }
        #expect(f.container.playerState.currentIndex == 1)
        #expect(f.resolver.resolveCount > 0)
        await f.player.stop()
    }
}
