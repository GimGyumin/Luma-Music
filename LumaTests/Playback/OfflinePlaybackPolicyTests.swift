// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import Testing
@testable import Luma

struct OfflinePlaybackPolicyTests {
    private let songs = ["a", "b", "c", "d"].map { DisplayableSong(id: $0, title: $0, duration: 100) }

    @Test func aReachableServerPlaysTheWholeList() {
        let queue = OfflinePlaybackPolicy.queue(songs, startIndex: 2, onDevice: nil)
        #expect(queue.songs.map(\.id) == ["a", "b", "c", "d"])
        #expect(queue.startIndex == 2)
    }

    @Test func playStartsWithTheFirstSongOnTheDevice() {
        let queue = OfflinePlaybackPolicy.queue(songs, startIndex: nil, onDevice: ["b", "d"])
        #expect(queue.songs.map(\.id) == ["b", "d"])
        #expect(queue.startIndex == 0)
    }

    @Test func aTappedSongKeepsItsPlaceAmongThePlayableOnes() {
        let queue = OfflinePlaybackPolicy.queue(songs, startIndex: 3, onDevice: ["b", "d"])
        #expect(queue.songs[queue.startIndex].id == "d")
    }

    /// The listener hears why, instead of a different song.
    @Test func aTappedSongWithoutACopyIsNotReplaced() {
        let queue = OfflinePlaybackPolicy.queue(songs, startIndex: 0, onDevice: ["b"])
        #expect(queue.songs[queue.startIndex].id == "a")
    }

    @Test func nothingOnTheDeviceLeavesTheListAlone() {
        let queue = OfflinePlaybackPolicy.queue(songs, startIndex: nil, onDevice: [])
        #expect(queue.songs.count == 4)
    }
}
