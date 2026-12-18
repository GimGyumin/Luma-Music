// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// Everything the fade decision needs, as values.
nonisolated struct CrossfadeRequest: Sendable, Equatable {
    /// The user's crossfade setting, in seconds.
    var fadeDuration: Double
    /// Seconds of *audible* audio left in the outgoing track.
    var remaining: Double
    var trackDuration: Double
    var hasNext: Bool
    var repeatOne: Bool

    /// The outgoing track's tail loudness, oldest window first (0.5 s windows).
    var outgoingTailDB: [Float]? = nil
    /// The outgoing track's tempo, when the on-device analysis trusts it.
    var outgoingTempo: TempoEstimate? = nil
    /// The incoming track's head loudness, in time order.
    var incomingHeadDB: [Float]? = nil
    /// Window length of the two series above.
    var windowSeconds: Double = 0.5
}

/// What the fade should do, and why. The reason string goes to the crossfade log, so "why did it
/// fade early / not at all" is answerable from a device log.
nonisolated struct CrossfadePlan: Sendable, Equatable {
    enum Kind: String, Sendable {
        /// Fade the outgoing track out and the incoming one in.
        case fade
        /// A deliberate segue (loud right to the cut into a loud start): leave the boundary to
        /// gapless playback instead of smearing two mastered transitions into each other.
        case hardCut
        /// No fade for this transition.
        case disabled
    }

    let kind: Kind
    let fadeOutDuration: Double
    let fadeInDuration: Double
    /// Seconds of audible audio left when the fade-out has to begin.
    let startRemaining: Double
    let reason: String

    /// Both a normal crossfade and a hard cut are audible transitions; only `disabled` leaves the
    /// boundary to the transport's own end-of-track path.
    var isEnabled: Bool { kind != .disabled }
}

/// Adapts a fixed crossfade duration to the two tracks actually meeting.
///
/// All thresholds are Luma's own choices, tuned on Luma's analysis output
/// (see docs/IMPLEMENTATION-PROVENANCE.md):
/// - A tail that is already well below the track's own body can start fading earlier,
///   because lowering an already quiet passage is barely perceptible. Fade-out and fade-in
///   may differ in length. Apple's US8553504B2 ("Crossfading of audio signals") describes a
///   related idea; it is listed for patent review in LICENSE-AUDIT.md.
/// - A track that is still loud at its very end followed by a loud start is treated as an
///   intentional segue and is not blended.
/// - A blend with less than ~0.6 s to work with is dropped (two beats at 200 BPM).
///
/// This only decides *when* a fade begins and how long it runs. It never shortens the
/// user's setting without a reason.
nonisolated enum CrossfadePlanner {
    /// A tail this far below the track's own body is "already quiet".
    static let quietTailRelativeDB: Float = -12
    /// An absolute floor for the same idea when only the tail was analysed.
    static let quietTailDB: Float = -30
    /// The longest a quiet tail may extend the fade-out, as a multiple of the user's setting.
    static let maximumTailStretch: Double = 1.5
    /// Tail level (dBFS RMS, last half second) at which a track ends "while still loud",
    /// and the start level that makes the pair a segue rather than a blend.
    static let hardCutTailDB: Float = -10
    static let hotStartDB: Float = -16
    /// Shortest useful blend: two beats at 200 BPM.
    static let minimumFadeDuration: Double = 0.6
    /// A fade may not eat more than this share of the track it belongs to.
    static let maximumTrackShare: Double = 0.4

    static func plan(_ request: CrossfadeRequest) -> CrossfadePlan {
        // Whole beats: a blend that ends exactly on the beat grid is the audible difference
        // between a fade and a mix. Only a reliable estimate inside the tolerance may move the
        // user's duration (see `MixAnalysis.beatAlignedDuration`).
        let requested = request.fadeDuration
        let aligned = MixAnalysis.beatAlignedDuration(
            requested, tempo: request.outgoingTempo, minimum: minimumFadeDuration
        )
        let base = aligned
        guard request.hasNext else { return disabled("no-next") }
        guard !request.repeatOne else { return disabled("repeat-one") }
        guard base >= minimumFadeDuration else { return disabled("duration-too-short") }
        guard request.trackDuration > 2 * base else { return disabled("short-track") }

        let window = max(0.1, request.windowSeconds)
        let tail = request.outgoingTailDB ?? []
        let head = request.incomingHeadDB ?? []
        let tailLevel = meanLevel(tail, last: base, windowSeconds: window)
        // The series starts at the top of the analysed tail, so its first windows stand in for
        // the track's body when only the tail was decoded.
        let tailBody = meanLevel(tail, first: bodyReferenceSeconds, windowSeconds: window)
        let startLevel = peakLevel(head, first: base, windowSeconds: window)

        // A loud tail into a loud start is an arrangement, not a blend candidate: fade as briefly
        // as is still audible so the segue is heard as one, without smearing it or leaving a gap
        // that this engine cannot bridge (it cannot overlap two decoders).
        if let tailLevel, let startLevel,
           tailLevel >= hardCutTailDB, startLevel >= hotStartDB {
            return CrossfadePlan(kind: .hardCut, fadeOutDuration: minimumFadeDuration,
                                 fadeInDuration: minimumFadeDuration,
                                 startRemaining: minimumFadeDuration, reason: "hard-cut-segue")
        }

        var fadeOut = base
        var reason = aligned != requested ? "beat-aligned" : "default"
        if let tailLevel {
            let quiet = tailBody.map { tailLevel <= $0 + quietTailRelativeDB } ?? (tailLevel <= quietTailDB)
            if quiet, request.remaining > base {
                fadeOut = min(base * maximumTailStretch, request.trackDuration * maximumTrackShare)
                reason = "quiet-tail"
            }
        }

        fadeOut = max(minimumFadeDuration, min(fadeOut, request.trackDuration * maximumTrackShare))
        // The incoming track is faded in from silence by the new engine, so its fade never needs
        // to be longer than the outgoing one; keeping the user's value is the least surprising.
        let fadeIn = base
        return CrossfadePlan(kind: .fade, fadeOutDuration: fadeOut, fadeInDuration: fadeIn,
                             startRemaining: fadeOut, reason: reason)
    }

    private static let bodyReferenceSeconds: Double = 3

    /// Mean dBFS over the first `seconds` of a window series.
    static func meanLevel(_ levels: [Float], first seconds: Double, windowSeconds: Double) -> Float? {
        guard !levels.isEmpty else { return nil }
        let count = max(1, min(levels.count, Int((seconds / windowSeconds).rounded())))
        return mean(levels.prefix(count))
    }

    /// Mean dBFS over the last `seconds` of a window series.
    static func meanLevel(_ levels: [Float], last seconds: Double, windowSeconds: Double) -> Float? {
        guard !levels.isEmpty else { return nil }
        let count = max(1, min(levels.count, Int((seconds / windowSeconds).rounded())))
        return mean(levels.suffix(count))
    }

    /// Loudest window of the first `seconds` of a window series.
    static func peakLevel(_ levels: [Float], first seconds: Double, windowSeconds: Double) -> Float? {
        guard !levels.isEmpty else { return nil }
        let count = max(1, min(levels.count, Int((seconds / windowSeconds).rounded())))
        return levels.prefix(count).max()
    }

    private static func mean(_ levels: some Sequence<Float>) -> Float? {
        var sum: Float = 0
        var count = 0
        for level in levels {
            guard level.isFinite else { continue }
            sum += level
            count += 1
        }
        guard count > 0 else { return nil }
        return sum / Float(count)
    }

    private static func disabled(_ reason: String) -> CrossfadePlan {
        CrossfadePlan(kind: .disabled, fadeOutDuration: 0, fadeInDuration: 0,
                      startRemaining: 0, reason: reason)
    }
}
