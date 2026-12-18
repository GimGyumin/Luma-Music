// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import Luma

@Suite("Playback session store")
@MainActor
struct PlaybackSessionStoreTests {
    private let account = UUID()
    private let authority = PlaybackAuthority()
    private let songs = (0..<4).map { DisplayableSong(id: "s\($0)", title: "Song \($0)", duration: 180) }

    private func makeStore() throws -> PlaybackSessionStore {
        PlaybackSessionStore(service: PlaybackSessionService(modelContainer: try .luma(inMemory: true)))
    }

    private func publication(_ sequence: UInt64) -> PlaybackPublication {
        PlaybackPublication(context: authority.snapshot, sequence: sequence, authority: authority)
    }

    private func payload(index: Int, position: TimeInterval) -> SessionPayload {
        SessionPayload(currentIndex: index, currentPosition: position, queue: songs,
                       currentTrack: songs[index], repeatMode: .off)
    }

    private func session(index: Int, position: TimeInterval = 0, duration: TimeInterval = 180,
                         repeatMode: RepeatMode = .off, boundary: Int? = nil) -> RestoredSession {
        RestoredSession(queue: songs, currentIndex: index, currentPosition: position,
                        currentTrackDuration: duration, repeatMode: repeatMode, originalQueueEndIndex: boundary)
    }

    // MARK: - Checkpoints

    @Test(arguments: [(0.0, false), (0.25, false), (0.3, true), (90, true),
                      (-1, false), (.nan, false), (.infinity, false)] as [(Double, Bool)])
    func aStoppedEnginesZeroIsNotACheckpoint(position: Double, expected: Bool) {
        #expect(PlaybackSessionStore.isCheckpoint(position) == expected)
    }

    @Test func aCheckpointMovesTheSavedPosition() async throws {
        let store = try makeStore()
        await store.save(payload(index: 1, position: 10), accountID: account, publication: publication(1))
        await store.saveCheckpoint(42, accountID: account, trackID: "s1", queueIndex: 1, publication: publication(2))
        let restored = await store.load(accountID: account)
        #expect(restored?.currentPosition == 42)
        #expect(restored?.currentIndex == 1)
    }

    @Test func aCheckpointForAnotherSongOrLaunchIsIgnored() async throws {
        let service = PlaybackSessionService(modelContainer: try .luma(inMemory: true))
        let store = PlaybackSessionStore(service: service)
        await store.save(payload(index: 1, position: 10), accountID: account, publication: publication(1))
        await store.saveCheckpoint(42, accountID: account, trackID: "s2", queueIndex: 1, publication: publication(2))
        // Same account, song and index, but an identity from a different launch.
        await PlaybackSessionStore(service: service)
            .saveCheckpoint(60, accountID: account, trackID: "s1", queueIndex: 1, publication: publication(3))
        #expect(await store.load(accountID: account)?.currentPosition == 10)
    }

    @Test func nothingIsSavedWithoutAnAccountOrSong() async throws {
        let store = try makeStore()
        await store.save(payload(index: 0, position: 10), accountID: nil, publication: publication(1))
        await store.save(SessionPayload(currentIndex: 0, currentPosition: 10, queue: songs, currentTrack: nil,
                                        repeatMode: .off), accountID: account, publication: publication(2))
        #expect(await store.load(accountID: account) == nil)
    }

    // MARK: - Restored queue

    @Test func onlyAFinishedNonRepeatingQueueIsParked() {
        #expect(session(index: 3, position: 180).isParkedAtQueueEnd)
        #expect(!session(index: 3, position: 170).isParkedAtQueueEnd)
        #expect(!session(index: 2, position: 180).isParkedAtQueueEnd)
        #expect(!session(index: 3, position: 180, repeatMode: .all).isParkedAtQueueEnd)
        #expect(!session(index: 3, position: 0, duration: 0).isParkedAtQueueEnd)
    }

    @Test func turningAutoplayOffDropsItsSuggestions() {
        let kept = session(index: 0, boundary: 2).installedQueue(allowsAutoExtend: true)
        #expect(kept.songs.count == 4)
        #expect(kept.originalEndIndex == 2)

        let trimmed = session(index: 0, boundary: 2).installedQueue(allowsAutoExtend: false)
        #expect(trimmed.songs.map(\.id) == ["s0", "s1"])
        #expect(trimmed.originalEndIndex == nil)
    }

    @Test func theCurrentSongSurvivesTrimming() {
        // Playing a suggestion: everything up to it stays.
        #expect(session(index: 2, boundary: 1).installedQueue(allowsAutoExtend: false).songs.count == 3)
        // A boundary past the end must not crash.
        #expect(session(index: 0, boundary: 9).installedQueue(allowsAutoExtend: false).songs.count == 4)
    }
}
