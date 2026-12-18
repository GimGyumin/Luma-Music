// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// Holds listening time and the reporting identity of a single playback occurrence.
nonisolated struct PlaybackListeningSession: Sendable {
    private(set) var id = UUID()
    var recordedID: UUID?
    var trackStart: Date?
    var accumulatedSeconds: TimeInterval = 0
    var segmentStart: Date? {
        didSet {
            segmentStartedUptime = segmentStart.map {
                ProcessInfo.processInfo.systemUptime - max(0, Date().timeIntervalSince($0))
            }
        }
    }
    private var segmentStartedUptime: TimeInterval?
    private var threshold = ScrobbleThresholdDetector()

    private var segmentDuration: TimeInterval {
        segmentStartedUptime.map { max(0, ProcessInfo.processInfo.systemUptime - $0) } ?? 0
    }

    var listenedDuration: TimeInterval { accumulatedSeconds + segmentDuration }
    var hasScrobbled: Bool { threshold.fired }

    mutating func crossesScrobbleThreshold(trackDuration: TimeInterval) -> Bool {
        let duration = listenedDuration
        return threshold.check(duration: trackDuration, accumulated: duration)
    }

    mutating func endSegment() {
        guard segmentStart != nil else { return }
        accumulatedSeconds = listenedDuration
        segmentStart = nil
    }

    mutating func beginTrack() {
        id = UUID()
        accumulatedSeconds = 0
        trackStart = Date()
        segmentStart = nil
        threshold.reset()
    }

    mutating func clearTiming() {
        accumulatedSeconds = 0
        segmentStart = nil
        trackStart = nil
    }
}
