// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.

import Foundation

/// Immutable, text-free timing data. Build once when display rows change, not
/// on every karaoke frame. Row order and overlapping vocal parts are preserved.
nonisolated struct LyricPlaybackTimeline: Sendable {
    private struct Entry: Sendable {
        let index: Int
        let start: Int
        let end: Int?
        let secondary: Bool
        let preservesSourceTiming: Bool
    }

    private let entries: [Entry]
    private let leafCount: Int
    private let maximumEnds: [Int]
    private let upcomingLeads: [Int?]
    private let leadEntries: [Entry]

    init(rows: [LyricDisplayRow]) {
        let entries = rows.enumerated().compactMap { index, row -> Entry? in
            guard let start = row.startMs,
                  !row.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return Entry(index: index, start: start, end: row.endMs, secondary: row.isSecondaryAgent,
                         preservesSourceTiming: row.preservesSourceTiming)
        }.sorted { ($0.start, $0.index) < ($1.start, $1.index) }
        self.entries = entries
        var leads: [Entry] = []
        for entry in entries where !entry.secondary && leads.last?.start != entry.start {
            leads.append(entry)
        }
        leadEntries = leads
        var leaves = 1
        while leaves < entries.count { leaves *= 2 }
        leafCount = leaves
        var ends = Array(repeating: Int.min, count: leaves * 2)
        for index in entries.indices { ends[leaves + index] = entries[index].end ?? Int.max }
        if leaves > 1 {
            for index in stride(from: leaves - 1, through: 1, by: -1) {
                ends[index] = max(ends[index * 2], ends[index * 2 + 1])
            }
        }
        maximumEnds = ends
        // Preserve the original display-order fallback even for unsorted input.
        var upcoming = [Int?](repeating: nil, count: entries.count + 1)
        for index in entries.indices.reversed() {
            let next = upcoming[index + 1]
            upcoming[index] = entries[index].secondary ? next
                : min(entries[index].index, next ?? entries[index].index)
        }
        upcomingLeads = upcoming
    }

    func nextStart(after milliseconds: Int, leadOnly: Bool = false) -> Int? {
        if leadOnly {
            let index = firstLeadAfter(milliseconds)
            return leadEntries.indices.contains(index) ? leadEntries[index].start : nil
        }
        let index = firstStart(after: milliseconds, count: entries.count) { entries[$0].start }
        return entries.indices.contains(index) ? entries[index].start : nil
    }

    /// Lead focus stays with the most recent start through a short gap or an overlapping vocal.
    func latestStartedLead(at milliseconds: Int) -> Int? {
        let index = firstLeadAfter(milliseconds) - 1
        return leadEntries.indices.contains(index) ? leadEntries[index].index : nil
    }

    /// Give the animation time to move between LRC lines without advancing the vocal clock.
    func upcomingLineScrollCue(after milliseconds: Int) -> (index: Int, time: Int)? {
        let index = firstLeadAfter(milliseconds)
        guard index > 0, leadEntries.indices.contains(index) else { return nil }
        let previous = leadEntries[index - 1]
        let next = leadEntries[index]
        guard !previous.preservesSourceTiming, !next.preservesSourceTiming else { return nil }
        let (interval, overflow) = next.start.subtractingReportingOverflow(previous.start)
        let leadTime = overflow ? 240 : min(240, interval / 4)
        guard leadTime > 0 else { return nil }
        return (next.index, next.start - leadTime)
    }

    private func firstLeadAfter(_ milliseconds: Int) -> Int {
        firstStart(after: milliseconds, count: leadEntries.count) { leadEntries[$0].start }
    }

    private func firstStart(after milliseconds: Int, count: Int, startAt: (Int) -> Int) -> Int {
        var low = 0, high = count
        while low < high {
            let middle = low + (high - low) / 2
            if startAt(middle) <= milliseconds { low = middle + 1 }
            else { high = middle }
        }
        return low
    }

    func activeRows(for milliseconds: Int) -> (primary: Int?, indices: Set<Int>) {
        var indices = Set<Int>()
        var primaryLead: Entry?
        var primaryAny: Entry?
        let firstFuture = firstStart(after: milliseconds, count: entries.count) { entries[$0].start }
        // Skip entire expired subtrees. Cost follows active overlap, rather than the
        // document length, without a forward-only cursor that could break backward seeks.
        func collect(_ node: Int, _ lower: Int, _ upper: Int) {
            guard lower < firstFuture, maximumEnds[node] >= milliseconds else { return }
            if upper - lower > 1 {
                let middle = lower + (upper - lower) / 2
                collect(node * 2, lower, middle)
                collect(node * 2 + 1, middle, upper)
                return
            }
            let entry = entries[lower]
            if let end = entry.end, milliseconds >= end { return }
            indices.insert(entry.index)
            if primaryAny.map({ entry.start > $0.start || (entry.start == $0.start && entry.index < $0.index) }) ?? true { primaryAny = entry }
            // A simultaneous lead keeps the first display row as primary.
            if !entry.secondary,
               primaryLead.map({ entry.start > $0.start || (entry.start == $0.start && entry.index < $0.index) }) ?? true {
                primaryLead = entry
            }
        }
        collect(1, 0, leafCount)

        if indices.isEmpty {
            if let upcomingLead = upcomingLeads[firstFuture] { return (upcomingLead, [upcomingLead]) }
            return (nil, [])
        }
        return (primaryLead?.index ?? primaryAny?.index, indices)
    }
}
