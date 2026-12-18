// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// One reading of what an item actually received from the network.
///
/// Filled from `AVPlayerItem.accessLog()` (`AVPlayerItemAccessLogEvent`): the empirical throughput
/// across everything downloaded for the item, the bytes and transfer time behind that number, and
/// the stall count. Reading it is free — it is a snapshot the framework already keeps — and it is
/// the only measurement of the *delivered* stream this app can obtain without a second request.
nonisolated struct MediaStreamObservation: Sendable, Equatable {
    /// The framework's own throughput figure, bits per second as a rounded kbps value.
    var observedBitRateKbps: Int?
    /// What the server advertises for the stream currently being played.
    var indicatedBitRateKbps: Int?
    var numberOfStalls: Int = 0
    var mediaRequests: Int = 0
    var bytesTransferred: Int64 = 0
    /// Accumulated *active transfer* time in seconds. Excludes time spent playing from the buffer,
    /// so a slow trickle over a long track cannot be averaged down by idle time.
    var transferDuration: TimeInterval = 0
    /// Segment count, or `nil` when it is not observable. `AVPlayerItemAccessLogEvent`
    /// does not expose `numberOfSegmentsDownloaded` to Swift on this SDK, and an
    /// unmeasured value must stay absent rather than be invented as zero or a sentinel.
    var segmentsDownloaded: Int?
    /// Host only: an access log URI carries the signed stream URL, which must not be published.
    var serverHost: String?

    /// Throughput measured from bytes and transfer time, in kbps.
    ///
    /// Preferred over `observedBitRateKbps` for a progressive (non-HLS) stream: the framework's
    /// observed figure is a segment-download statistic and stays empty when there are no segments.
    var measuredKbps: Int? {
        guard transferDuration.isFinite, transferDuration >= 1, bytesTransferred > 0 else { return nil }
        let kbps = Double(bytesTransferred) * 8 / 1_000 / transferDuration
        guard kbps.isFinite, kbps >= 1, kbps < 10_000_000 else { return nil }
        return Int(kbps.rounded())
    }

    /// The best throughput estimate this reading supports.
    var throughputKbps: Int? { measuredKbps ?? observedBitRateKbps }

    /// Total bytes actually pulled, in MiB, for a diagnostics line.
    var transferredMegabytes: Double? {
        guard bytesTransferred > 0 else { return nil }
        return Double(bytesTransferred) / (1_024 * 1_024)
    }
}

/// Decides whether a stall is evidence that the link cannot carry the stream.
///
/// The user's policy is explicit: a temporary speed drop alone never lowers quality. A stall is
/// only proof of a bandwidth problem when the throughput this item actually received is below the
/// stream's own bit rate — otherwise the same bytes were arriving fine and something else (a server
/// encode that had not started, a redirect, a decode hiccup) stopped playback, and re-requesting the
/// same quality is the correct answer. A second stall is proof on its own: the same-quality retry
/// has already been tried and failed.
nonisolated enum PlaybackUnderrunEvidence {
    /// Below this the transfer window cannot separate a stalled server from a slow link, and a
    /// downgrade would be decided on noise.
    static let minimumTransferSeconds: TimeInterval = 2
    /// Measured throughput must fall this far below the stream's bit rate. A link measuring close to
    /// the stream's own rate is keeping up with it.
    static let shortfallRatio = 0.9
    /// From this stall count on, repeated failure outweighs a healthy-looking average.
    static let repeatedStallCount = 2

    /// True only when a measurement shows the link cannot carry the stream.
    ///
    /// A missing access log, an unknown stream bit rate, a transfer window too short to separate
    /// a slow link from a stalled server, and a window with no throughput figure are all *absent*
    /// evidence, not evidence of a shortfall. The user's policy forbids lowering quality on noise,
    /// so those cases must keep the stream where it is; only a measured shortfall, or a repeated
    /// stall, may downgrade.
    static func permitsDowngrade(observation: MediaStreamObservation?, requiredKbps: Int?) -> Bool {
        // No access log (the AudioStreaming engine, an item that just started): behaviour is
        // unchanged, because there is no evidence to contradict the existing decision.
        guard let observation else { return true }
        if observation.numberOfStalls >= repeatedStallCount { return true }
        guard let requiredKbps, requiredKbps > 0 else { return true }
        // Short or unmeasured window: inconclusive, so no downgrade.
        guard observation.transferDuration >= minimumTransferSeconds,
              let measured = observation.throughputKbps else { return false }
        return Double(measured) < Double(requiredKbps) * shortfallRatio
    }

    /// True when the observation explains a stall as a bandwidth shortfall, for logging.
    static func describesShortfall(observation: MediaStreamObservation?, requiredKbps: Int?) -> Bool {
        guard let observation, let requiredKbps, requiredKbps > 0,
              observation.transferDuration >= minimumTransferSeconds,
              let measured = observation.throughputKbps else { return false }
        return Double(measured) < Double(requiredKbps) * shortfallRatio
    }
}
