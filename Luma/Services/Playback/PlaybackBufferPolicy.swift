// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// One prompt command per new item or explicit seek. Normal underruns belong to
/// AVFoundation's automatic waiting policy, even if the clock briefly advances.
nonisolated struct PromptPlaybackGate {
    private(set) var isArmed = false

    mutating func reset(armed: Bool) {
        isArmed = armed
    }

    mutating func didStartPlaying() { isArmed = false }

    mutating func consume(position: Double) -> Bool {
        guard isArmed, position.isFinite else { return false }
        isArmed = false
        return true
    }
}

/// Forward-buffer targets after startup, not startup thresholds. AVFoundation retains control
/// of when playback is sustainable; local files need no network cushion.
nonisolated enum PlaybackBufferPolicy {
    /// A wireless route (AirPlay / Bluetooth) adds a second buffer outside this process: the
    /// receiver acknowledges and re-buffers what AVPlayer sends. Filling the same shallow
    /// cushion that suits the built-in speaker leaves the route to negotiate a restart at the
    /// start of a track, so those routes ask for a deeper reservoir and a larger first cushion.
    static func forwardBuffer(isLocal: Bool, isLimited: Bool, isWireless: Bool = false) -> TimeInterval {
        guard !isLocal else { return 0 }
        if isWireless { return isLimited ? 30 : 20 }
        return isLimited ? 20 : 10
    }

    /// A one-time startup cushion for finite progressive streams. Normal underruns still
    /// use AVFoundation's automatic stall recovery and the larger forward-buffer target.
    /// Keep the full 1s cushion on metered/constrained links; on unmetered Wi-Fi 0.35s
    /// removes a noticeable first-audio delay while the later 10s target still protects
    /// playback from ordinary jitter. A wireless route keeps a larger cushion (see
    /// `forwardBuffer`) because an underrun there costs a route renegotiation.
    static func startupBuffer(isLimited: Bool, isWireless: Bool = false) -> TimeInterval {
        startupBuffer(isLimited: isLimited, route: isWireless ? .airPlay : .device)
    }

    /// Where the first decoded audio goes. Bluetooth shares AirPlay's cushion again: a
    /// 0.6 s start tried on 2026-12-10 risks an early underrun on a slow server, after
    /// which AVPlayer waits far longer than the time the shorter start saved.
    enum StartupRoute: Sendable, Equatable { case device, bluetooth, airPlay }

    static func startupBuffer(isLimited: Bool, route: StartupRoute) -> TimeInterval {
        switch route {
        case .airPlay, .bluetooth: return isLimited ? 2.5 : 1.5
        case .device: return isLimited ? 1 : 0.35
        }
    }

    /// Forward buffer that reacts to what the stream actually measured.
    ///
    /// The fixed values above are a floor, not a target: a link that is only just keeping up
    /// (or that has already stalled) needs a deeper reservoir, while one delivering several
    /// times the stream's bit rate does not. Only the amount of the *chosen* stream that is
    /// buffered changes here — never the quality the user selected.
    static func adaptiveForwardBuffer(
        isLocal: Bool,
        isLimited: Bool,
        isWireless: Bool,
        measuredKbps: Int?,
        requiredKbps: Int?,
        stalls: Int
    ) -> TimeInterval {
        let base = forwardBuffer(isLocal: isLocal, isLimited: isLimited, isWireless: isWireless)
        guard base > 0 else { return 0 }
        let ceiling: TimeInterval = isWireless ? 45 : 30
        func scaled(_ factor: Double) -> TimeInterval { min(ceiling, base * factor) }
        guard let measuredKbps, measuredKbps > 0,
              let requiredKbps, requiredKbps > 0 else {
            return stalls > 0 ? scaled(1.5) : base
        }
        let ratio = Double(measuredKbps) / Double(requiredKbps)
        if stalls > 0 || ratio < 1.15 { return scaled(2) }
        if ratio > 2.5 { return base }
        return scaled(1.5)
    }

    /// Limits how often the live forward-buffer target is re-applied.
    ///
    /// Media3's `DefaultLoadControl` re-evaluates its buffer targets continuously while the
    /// loader is active, rather than only when playback starts. Luma reads the same kind of
    /// evidence from `AVPlayerItemAccessLog` and re-applies it to the native item, but a
    /// KVO-based update per tick would churn `preferredForwardBufferDuration`. A five-second
    /// review interval plus a delta hysteresis keeps that work bounded and avoids a buffer
    /// target oscillating on noise. Quality is never part of this decision.
    nonisolated struct ForwardBufferReview: Sendable, Equatable {
        static let interval: TimeInterval = 5
        static let increaseThreshold: Double = 2
        static let decreaseThreshold: Double = 5
        private var lastAppliedAt: TimeInterval?

        mutating func shouldApply(
            now: TimeInterval,
            current: Double,
            target: Double,
            playing: Bool,
            transitioning: Bool,
            seeking: Bool
        ) -> Bool {
            guard playing, !transitioning, !seeking,
                  current.isFinite, target.isFinite else { return false }
            let delta = target - current
            guard delta >= Self.increaseThreshold || delta <= -Self.decreaseThreshold else { return false }
            if let lastAppliedAt, now - lastAppliedAt < Self.interval { return false }
            lastAppliedAt = now
            return true
        }
    }

    /// Whether the next queue entry may be handed to the player ahead of time.
    ///
    /// On a wireless route an unprepared boundary is not a short gap: `PlayerService` has to
    /// destroy the native player, which tears the external playback session down and rebuilds
    /// it. A pre-inserted item is buffered by AVFoundation for the rest of the current track, so
    /// that route may prepare the successor with far less already buffered.
    static func canPrepareNext(isLocal: Bool, bufferedAhead: Double, remaining: Double,
                               isWireless: Bool = false) -> Bool {
        if isLocal { return true }
        guard bufferedAhead.isFinite, remaining.isFinite, remaining > 0 else { return false }
        guard !isWireless else { return bufferedAhead >= min(1.5, max(0.5, remaining - 0.5)) }
        return bufferedAhead >= min(5, max(1, remaining - 0.5))
    }

    static func canStartPromptly(bufferedAhead: Double, minimum: Double) -> Bool {
        bufferedAhead.isFinite && minimum.isFinite && minimum > 0 && bufferedAhead >= minimum
    }

    /// Only the range containing the playhead cushions playback after a seek.
    static func bufferedAhead(position: Double, ranges: [(start: Double, duration: Double)]) -> Double {
        guard position.isFinite else { return 0 }
        return ranges.reduce(0) { result, range in
            let end = range.start + range.duration
            guard range.start.isFinite, end.isFinite,
                  range.start <= position, position < end else { return result }
            return max(result, end - position)
        }
    }
}

/// Guards a restored seek from being injected into a live/user-started attempt.
/// The source swap is asynchronous, so the transport intent is as important as the
/// visible state: a Play tap can arrive before SwiftUI publishes `.loading`.
nonisolated enum RestorationAdmissionPolicy {
    static func permits(trackMatches: Bool, playbackState: PlaybackState,
                        intent: PlaybackIntent?) -> Bool {
        trackMatches && playbackState == .paused && intent != .play
    }
}

/// Position samples that must not erase a real paused/restored clock.
nonisolated enum PlaybackPositionPolicy {
    /// Engine teardown and stream resets report 0 before a new item is scheduled.
    /// While the transport is paused/loading/recovering that zero is not a user seek;
    /// a real seek or a new track commits its position explicitly elsewhere.
    static func shouldPreserveZeroReset(engineProgress: Double, previousPosition: Double,
                                       playbackState: PlaybackState,
                                       engineIsProducing: Bool) -> Bool {
        engineProgress.isFinite && engineProgress <= 0.01
            && previousPosition > 1
            && !engineIsProducing
            && playbackState != .playing
    }
}

/// A persistent wait emits only one KVO event. Sample the media clock using monotonic time
/// so both initial buffering and a later underrun have the same bounded recovery policy.
nonisolated struct PlaybackStallMonitor {
    var threshold: TimeInterval = 12 // Startup watchdog; live output supplies its own threshold.
    var maximumSampleGap: TimeInterval = .infinity
    private var lastObservation: TimeInterval?
    private var lastMediaTime: Double?
    private var stalledSince: TimeInterval?

    mutating func observe(
        mediaTime: Double, now: TimeInterval, cannotPlay: Bool, isSeeking: Bool
    ) -> Bool {
        defer { lastMediaTime = mediaTime.isFinite ? mediaTime : nil; lastObservation = now }
        if let lastObservation, now - lastObservation > maximumSampleGap { stalledSince = nil }
        let advancing = mediaTime.isFinite && lastMediaTime.map { mediaTime - $0 >= 0.05 } == true
        let jumpedBack = mediaTime.isFinite && lastMediaTime.map { mediaTime < $0 - 0.05 } == true
        guard cannotPlay, !isSeeking, !advancing, !jumpedBack else {
            stalledSince = nil
            return false
        }
        if stalledSince == nil { stalledSince = now }
        return now - (stalledSince ?? now) >= threshold
    }
}

/// Advancing media time, rather than a single engine callback, admits a next-stream request.
nonisolated struct PlaybackPreparationStability {
    private var previous: Double?
    private var previousSample: TimeInterval?
    private var stableSince: TimeInterval?

    mutating func observe(mediaTime: Double, now: TimeInterval, isPlaying: Bool,
                          requiredDuration: TimeInterval = 2) -> Bool {
        defer { previous = mediaTime; previousSample = now }
        guard isPlaying, mediaTime.isFinite, mediaTime >= 0,
              let previous, let previousSample, now >= previousSample,
              now - previousSample <= 2,
              mediaTime > previous + 0.01 else {
            stableSince = nil
            return false
        }
        if stableSince == nil { stableSince = previousSample }
        return now - (stableSince ?? now) >= requiredDuration
    }
}

/// Automatic work is bounded per account revision, song, and requested quality.
/// Explicit downloads remain independent and can be retried immediately by the user.
nonisolated struct AutomaticMediaRetryPolicy {
    private struct Failure { let attempts: Int; let retryAt: Date }
    private var failures: [String: Failure] = [:]

    func permits(_ key: String, now: Date = Date()) -> Bool {
        failures[key].map { $0.attempts < 3 && now >= $0.retryAt } ?? true
    }

    mutating func succeeded(_ key: String) { failures[key] = nil }

    mutating func failed(_ key: String, error: Error, now: Date = Date()) {
        guard PlaybackFailure.classify(error).kind != .cancelled else { return }
        let attempts = (failures[key]?.attempts ?? 0) + 1
        let delay = max(attempts == 1 ? 60.0 : 300.0, Self.serverDelay(error) ?? 0)
        if failures.count >= 128, failures[key] == nil, let oldest = failures.min(by: { $0.value.retryAt < $1.value.retryAt })?.key {
            failures[oldest] = nil
        }
        failures[key] = Failure(attempts: attempts, retryAt: now.addingTimeInterval(delay))
    }

    private static func serverDelay(_ error: Error, depth: Int = 0) -> TimeInterval? {
        if let http = error as? HTTPTransferFailure { return http.retryAfter }
        if depth < 4, let error = error as? LumaError,
           case .downloadFailed(_, let underlying) = error { return serverDelay(underlying, depth: depth + 1) }
        return nil
    }
}
