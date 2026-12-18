// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// How deep a successor item is buffered before it hands over, by output route.
///
/// The numbers come from senders that had to make the same call:
/// - AirPlay 2 announces a 250 ms latency floor (`latencyMin 11025` frames ≈ 250 ms at 44.1 kHz
///   in owntone's SETUP plist and in airplay2-sender-cpp) and a receiver that holds roughly two
///   seconds of audio before it plays (`AIRPLAY_AUDIO_LATENCY_MS` plus the receiver's own
///   reservoir, and the 22050 + 44100-frame model in airplay2-sender-cpp).
/// - A boundary that reaches the receiver with only a shallow queue makes it re-negotiate on the
///   new item, which is heard as the stream dropping out and starting again.
///
/// A local output has no second buffer: AVFoundation's decoder hand-over needs a couple of
/// seconds and nothing more, so the value Luma already used (5 s) stays the default there.
nonisolated enum PreparedNextBufferPolicy {
    /// AirPlay 2's receiver-side latency floor.
    static let airPlayLatencySeconds: Double = 0.25
    /// Audio an AirPlay 2 receiver holds before it starts.
    static let airPlayReceiverBufferSeconds: Double = 2.0
    /// Seconds held for a successor queued behind the current item.
    static let localForwardBufferSeconds: Double = 5

    static func forwardBuffer(isLocal: Bool, isLimited: Bool, isWireless: Bool) -> Double {
        guard !isLocal else { return 0 }
        guard isWireless else { return localForwardBufferSeconds }
        return isLimited ? wirelessLimitedSeconds : wirelessSeconds
    }

    /// Wireless forward buffer on an unmetered path.
    static let wirelessSeconds: Double = 20
    /// Wireless forward buffer on a metered or constrained path.
    static let wirelessLimitedSeconds: Double = 30
}
