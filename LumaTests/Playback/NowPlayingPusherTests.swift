// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import Luma

@Suite("Now Playing pusher")
struct NowPlayingPusherTests {
    private func song(_ id: String, isrc: String? = nil) -> DisplayableSong {
        DisplayableSong(id: id, title: id, duration: 180, isrc: isrc)
    }

    @Test func aTransportChangeInvalidatesEarlierPushes() {
        let pusher = NowPlayingPusher()
        let started = pusher.epoch
        pusher.invalidate()
        #expect(pusher.epoch != started)
    }

    // MARK: - ISRC

    @Test func aLookedUpISRCBelongsToOneSong() {
        let pusher = NowPlayingPusher()
        pusher.setISRC("LOOKUP", forSongID: "a")
        #expect(pusher.isrc(for: song("a", isrc: "TAG")) == "LOOKUP")
        #expect(pusher.isrc(for: song("b", isrc: "TAG")) == "TAG")
        #expect(pusher.isrc(for: song("b")) == nil)
    }

    @Test(arguments: [nil, ""] as [String?])
    func anEmptyLookupKeepsTheServerTag(result: String?) {
        let pusher = NowPlayingPusher()
        pusher.setISRC(result, forSongID: "a")
        #expect(pusher.isrc(for: song("a", isrc: "TAG")) == "TAG")
    }

    @Test func stoppingForgetsTheLookup() {
        let pusher = NowPlayingPusher()
        pusher.setISRC("LOOKUP", forSongID: "a")
        pusher.clearISRC()
        #expect(pusher.isrc(for: song("a")) == nil)
    }

    @Test func aNewNudgeCancelsThePreviousOne() async {
        let pusher = NowPlayingPusher()
        let cancelled = await withCheckedContinuation { continuation in
            pusher.startHapticsNudge {
                // Returns early only when the task is cancelled.
                try? await Task.sleep(for: .seconds(60))
                continuation.resume(returning: Task.isCancelled)
            }
            pusher.startHapticsNudge {}
        }
        #expect(cancelled)
    }

    @Test func aTrackChangeCancelsThePrefetchToo() async {
        let pusher = NowPlayingPusher()
        let cancelled = await withCheckedContinuation { continuation in
            pusher.startISRCPrefetch {
                try? await Task.sleep(for: .seconds(60))
                continuation.resume(returning: Task.isCancelled)
            }
            pusher.cancelLookups()
        }
        #expect(cancelled)
    }

    // MARK: - Snapshots

    @Test func theSystemClockRunsOnlyWhileAudioPlays() {
        #expect(NowPlayingPusher.rate(requested: nil, playbackState: .playing) == 1)
        for state in [PlaybackState.idle, .loading, .buffering, .recovering, .paused] {
            #expect(NowPlayingPusher.rate(requested: nil, playbackState: state) == 0)
        }
        #expect(NowPlayingPusher.rate(requested: 0, playbackState: .playing) == 0)
        #expect(NowPlayingPusher.rate(requested: 1, playbackState: .loading) == 1)
    }

    @Test func positionStaysInsideAKnownDuration() {
        #expect(NowPlayingPusher.position(190, duration: 180) == 180)
        #expect(NowPlayingPusher.position(12, duration: 180) == 12)
        #expect(NowPlayingPusher.position(12, duration: 0) == 12)
    }

    @Test func aSnapshotCarriesTheSongQueueAndLookup() async {
        let pusher = NowPlayingPusher()
        pusher.setISRC("LOOKUP", forSongID: "a")
        let context = PlaybackContext(command: 1, epoch: 1)
        let publication = PlaybackPublication(context: context, sequence: 7, authority: PlaybackAuthority())
        let stamp = Date(timeIntervalSince1970: 100)
        let snapshot = pusher.snapshot(for: song("a"), duration: 180, position: 30, rate: 1,
                                       queue: (2, 9), publication: publication, timestamp: stamp)
        #expect(snapshot.trackId == "a")
        #expect(snapshot.isrc == "LOOKUP")
        #expect(snapshot.queueIndex == 2)
        #expect(snapshot.queueCount == 9)
        #expect(snapshot.playbackRate == 1)
        #expect(snapshot.artworkURL == nil)
        #expect(snapshot.isLiveStream == false)
        #expect(snapshot.publication?.sequence == 7)
        #expect(snapshot.timestamp == stamp)
    }
}
