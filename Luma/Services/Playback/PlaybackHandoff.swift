// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import Foundation

nonisolated struct CrossfadeGains: Equatable, Sendable {
    let outgoing: Float
    let incoming: Float

    /// Complementary gains preserve the amplitude of two aligned copies of one source.
    static func aligned(progress: Float, volume: Float) -> Self {
        let position = min(1, max(0, progress))
        return Self(outgoing: volume * (1 - position), incoming: volume * position)
    }
}

/// A handoff may adopt a prepared decoder only while the same item and transport revision own audio.
nonisolated struct PlaybackHandoffAnchor: Equatable, Sendable {
    let item: ObjectIdentifier
    let generation: UInt64
    let seekSequence: UInt64
}
