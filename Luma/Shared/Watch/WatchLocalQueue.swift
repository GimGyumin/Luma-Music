// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// The rows the watch holds while it plays the audio itself, and which one comes next.
///
/// Compiled into both targets; only the watch uses it, and the iPhone's test bundle covers it.
nonisolated struct WatchLocalQueue: Equatable, Sendable {
    private(set) var streams: [WatchStream]
    private(set) var current = 0
    var repeatMode: RepeatMode
    /// Offset of the page still to be asked for, or nil when everything is here.
    private(set) var nextOffset: Int?

    init(streams: [WatchStream], repeatMode: RepeatMode, nextOffset: Int?) {
        self.streams = streams
        self.repeatMode = repeatMode
        self.nextOffset = nextOffset
    }

    var currentStream: WatchStream? {
        streams.indices.contains(current) ? streams[current] : nil
    }

    /// The playing row and everything after it.
    var upcoming: [WatchStream] {
        Array(streams.dropFirst(current))
    }

    /// True when the playing row is close enough to the end that the next page is due.
    var needsMore: Bool {
        nextOffset != nil && streams.count - current <= 3
    }

    /// The row that follows when the playing one ends on its own.
    var following: Int? {
        repeatMode == .one ? currentStream.map { _ in current } : rowAfterCurrent
    }

    /// The row a press of Next moves to; repeating one song does not hold it back.
    var rowAfterCurrent: Int? {
        if streams.indices.contains(current + 1) { return current + 1 }
        // Wrapping waits until the last page has arrived.
        return repeatMode == .all && nextOffset == nil && !streams.isEmpty ? 0 : nil
    }

    var rowBeforeCurrent: Int? {
        if current > 0 { return current - 1 }
        return repeatMode == .all && nextOffset == nil && streams.count > 1 ? streams.count - 1 : nil
    }

    @discardableResult
    mutating func move(to row: Int) -> Bool {
        guard streams.indices.contains(row) else { return false }
        current = row
        return true
    }

    /// Swaps the playing row to its second address, once. False when it has none.
    mutating func useFallback() -> Bool {
        guard streams.indices.contains(current), let url = streams[current].fallbackURL else { return false }
        streams[current].url = url
        streams[current].fallbackURL = nil
        return true
    }

    /// Adds the page at `offset`; a reply that arrives twice, or late, is ignored.
    mutating func append(_ page: [WatchStream], from offset: Int, nextOffset: Int?) {
        guard offset == self.nextOffset else { return }
        streams += page
        self.nextOffset = nextOffset
    }
}
