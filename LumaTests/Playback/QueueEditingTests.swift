// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import Luma

@Suite("Queue editing")
@MainActor
struct QueueEditingTests {
    @Test func overlappingQueueEditsKeepTheCurrentTrackAndValidIndices() async throws {
        let container = try AppContainer(inMemory: true, engine: FakePlaybackEngine())
        let service = try #require(container.playerService as? PlayerService)
        let tracks = (0..<12).map { DisplayableSong(id: "\($0)", title: "Track \($0)") }
        container.playerState.queue = tracks
        container.playerState.currentIndex = 5
        container.playerState.currentTrack = tracks[5]
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<40 {
                group.addTask {
                    switch index % 4 {
                    case 0: await service.removeFromQueue(at: 11)
                    case 1: await service.clearQueueHistory()
                    case 2: await service.moveInQueue(fromIndex: 8, toIndex: 1)
                    default: await service.clearUpNext()
                    }
                }
            }
        }
        let state = container.playerState
        #expect(state.queue.indices.contains(state.currentIndex))
        #expect(state.queue[state.currentIndex].id == "5")
        await service.stop()
    }

    @Test func lateAutoplayResultsRespectCurrentPolicyAndDeduplicate() async throws {
        let container = try AppContainer(inMemory: true, engine: FakePlaybackEngine())
        let service = try #require(container.playerService as? PlayerService)
        let current = DisplayableSong(id: "current", title: "Current")
        let next = DisplayableSong(id: "next", title: "Next")
        let state = container.playerState
        state.queue = [current]
        state.currentTrack = current
        state.isAutoExtendEnabled = false
        await service.applyAutoExtend([next], serverID: nil)
        #expect(state.queue == [current])
        state.isAutoExtendEnabled = true
        state.repeatMode = .one
        await service.applyAutoExtend([next], serverID: nil)
        #expect(state.queue == [current])
        state.repeatMode = .off
        await service.applyAutoExtend([next], serverID: UUID())
        #expect(state.queue == [current])
        await service.applyAutoExtend([current, next, next], serverID: nil)
        #expect(state.queue == [current, next])
        #expect(state.originalQueueEndIndex == 1)
        await service.stop()
    }

    @Test func shuffleRestoreRetainsInsertedSongsAndDuplicateOccurrences() async throws {
        let container = try AppContainer(inMemory: true, engine: FakePlaybackEngine())
        let player = try #require(container.playerService as? PlayerService)
        let a = DisplayableSong(id: "a", title: "A"), b = DisplayableSong(id: "b", title: "B")
        let c = DisplayableSong(id: "c", title: "C"), d = DisplayableSong(id: "d", title: "D")
        container.playerState.queue = [a, b, c]
        container.playerState.currentTrack = a
        container.playerState.currentIndex = 0
        await player.toggleShuffle()
        await player.addToQueue(d)
        await player.playNext([b, b])
        await player.toggleShuffle()
        #expect(container.playerState.queue.map(\.id) == ["a", "b", "b", "b", "c", "d"])
        await player.stop()
    }

    @Test func playNextMovesTheAutoplayBoundaryBeforeRepeatTruncation() async throws {
        let container = try AppContainer(inMemory: true, engine: FakePlaybackEngine())
        let player = try #require(container.playerService as? PlayerService)
        let songs = ["a", "b", "c", "d"].map { DisplayableSong(id: $0, title: $0) }
        container.playerState.queue = songs
        container.playerState.currentTrack = songs[0]
        container.playerState.currentIndex = 0
        container.playerState.originalQueueEndIndex = 2
        container.playerState.repeatMode = .off
        await player.playNext(DisplayableSong(id: "x", title: "X"))
        #expect(container.playerState.originalQueueEndIndex == 3)
        await player.setRepeatMode(.all)
        #expect(container.playerState.queue.map(\.id) == ["a", "x", "b"])
        await player.stop()
    }
}
