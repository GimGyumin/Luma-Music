// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.
// Independent implementation from docs/clean-room/LYRIC_MOTION_SPEC.md.

import Foundation

/// Tracks which lyric lines are sounding and which should look current.
///
/// Forward playback advances an index cursor (amortized O(1) per update);
/// seeks, the first update and backwards time rebuild with binary search.
nonisolated struct LyricLineTimeline: Equatable, Sendable {

    /// Half-open interval `[start, end)` in milliseconds.
    nonisolated struct Span: Equatable, Hashable, Sendable {
        let start: Int
        let end: Int

        init(start: Int, end: Int) {
            self.start = start
            self.end = end
        }

        var isEmpty: Bool { end <= start }

        func contains(_ time: Int) -> Bool { start <= time && time < end }
    }

    /// An instrumental gap `[start, end)`. `previousLine` is −1 for an intro gap.
    nonisolated struct Gap: Equatable, Hashable, Sendable {
        let start: Int
        let end: Int
        let previousLine: Int

        init(start: Int, end: Int, previousLine: Int) {
            self.start = start
            self.end = end
            self.previousLine = previousLine
        }

        func contains(_ time: Int) -> Bool { start <= time && time < end }
    }

    nonisolated struct State: Equatable, Sendable {
        var time: Int = 0
        var sounding: Set<Int> = []
        var lit: Set<Int> = []
        var anchor: Int = 0
        var finished: Bool = false
        var gap: Gap? = nil

        var showsGapIndicator: Bool { gap != nil && lit.isEmpty }
    }

    /// Shortest silence (ms) treated as an instrumental gap; shorter breaths show no dots.
    static let gapThreshold = 5000

    let spans: [Span]
    let gaps: [Gap]
    private(set) var state = State()

    /// Running maximum end over `spans[0...i]`, used to find overlapping companions.
    private let prefixMaxEnd: [Int]
    /// Index of the last non-empty span at or before `i`, or −1.
    private let lastNonEmpty: [Int]
    /// Latest end of any span, or nil when there are no spans.
    private let latestEnd: Int?
    /// First span index whose start is after the last processed time.
    private var cursor = 0
    private var hasUpdated = false

    init(spans: [Span]) {
        self.spans = spans
        var gaps: [Gap] = []
        var prefix: [Int] = []
        var nonEmpty: [Int] = []
        prefix.reserveCapacity(spans.count)
        nonEmpty.reserveCapacity(spans.count)

        var gapScanEnd = 0
        var runningMax = Int.min
        var lastFilled = -1
        for (index, span) in spans.enumerated() {
            if span.start - gapScanEnd >= Self.gapThreshold {
                gaps.append(Gap(start: gapScanEnd, end: span.start, previousLine: index - 1))
            }
            gapScanEnd = max(gapScanEnd, span.end)
            runningMax = max(runningMax, span.end)
            prefix.append(runningMax)
            if !span.isEmpty { lastFilled = index }
            nonEmpty.append(lastFilled)
        }
        self.gaps = gaps
        self.prefixMaxEnd = prefix
        self.lastNonEmpty = nonEmpty
        self.latestEnd = spans.isEmpty ? nil : runningMax
    }

    @discardableResult
    mutating func update(to time: Int, seeking: Bool = false) -> State {
        let isJump = seeking || !hasUpdated || time < state.time
        hasUpdated = true

        var next = state
        next.time = time
        next.finished = latestEnd.map { time >= $0 } ?? false
        next.gap = activeGap(at: time)

        if isJump {
            rebuild(&next, at: time)
        } else {
            advance(&next, to: time)
        }

        if next.finished || (next.gap != nil && next.sounding.isEmpty) {
            next.lit = []
        }
        state = next
        return next
    }

    // MARK: - Forward playback

    private mutating func advance(_ next: inout State, to time: Int) {
        next.sounding = next.sounding.filter { spans[$0].contains(time) }

        var newlyStarted: [Int] = []
        while cursor < spans.count, spans[cursor].start <= time {
            if spans[cursor].contains(time) {
                newlyStarted.append(cursor)
                next.sounding.insert(cursor)
            }
            cursor += 1
        }

        guard !newlyStarted.isEmpty else { return }
        next.lit = next.lit.intersection(next.sounding).union(newlyStarted)
        next.anchor = next.lit.min() ?? 0
    }

    // MARK: - Jumps

    private mutating func rebuild(_ next: inout State, at time: Int) {
        let upper = firstSpanIndex(startingAfter: time)
        cursor = upper

        let pivotIndex = upper > 0 ? lastNonEmpty[upper - 1] : -1
        guard pivotIndex >= 0 else {
            next.lit = []
            next.sounding = []
            next.anchor = 0
            return
        }

        let pivotStart = spans[pivotIndex].start
        var lit: Set<Int> = [pivotIndex]
        var index = pivotIndex - 1
        // Earlier spans can only overlap while the running max end exceeds the pivot start.
        while index >= 0, prefixMaxEnd[index] > pivotStart {
            if spans[index].end > pivotStart { lit.insert(index) }
            index -= 1
        }

        next.lit = lit
        next.sounding = lit.filter { spans[$0].contains(time) }
        next.anchor = lit.min() ?? 0
    }

    // MARK: - Search helpers

    /// First index whose span starts strictly after `time` (upper bound).
    private func firstSpanIndex(startingAfter time: Int) -> Int {
        var low = 0
        var high = spans.count
        while low < high {
            let mid = (low + high) / 2
            if spans[mid].start <= time { low = mid + 1 } else { high = mid }
        }
        return low
    }

    private func activeGap(at time: Int) -> Gap? {
        var low = 0
        var high = gaps.count
        while low < high {
            let mid = (low + high) / 2
            if gaps[mid].start <= time { low = mid + 1 } else { high = mid }
        }
        guard low > 0 else { return nil }
        let candidate = gaps[low - 1]
        return candidate.contains(time) ? candidate : nil
    }
}
