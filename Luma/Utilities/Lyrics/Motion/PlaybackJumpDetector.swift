// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.
// Independent implementation from docs/clean-room/LYRIC_MOTION_SPEC.md.

import Foundation

/// Infers user seeks by comparing media-time advance with wall-clock advance.
nonisolated struct PlaybackJumpDetector: Equatable, Sendable {
    /// Largest wall-clock delta (ms) trusted as real playback time.
    static let maximumExpectedAdvance: Double = 1000
    /// Smallest allowed mismatch (ms) before an advance counts as a jump.
    static let minimumTolerance: Double = 200
    /// Extra tolerance as a fraction of the wall-clock delta while playing.
    static let toleranceFraction: Double = 0.5

    private var lastMediaMs: Double?
    private var lastWallMs: Double?

    init() {}

    mutating func reset() {
        lastMediaMs = nil
        lastWallMs = nil
    }

    mutating func isJump(mediaMs: Double, wallMs: Double, playing: Bool) -> Bool {
        guard mediaMs.isFinite, wallMs.isFinite else {
            reset()
            return false
        }
        defer {
            lastMediaMs = mediaMs
            lastWallMs = wallMs
        }
        guard let previousMedia = lastMediaMs, let previousWall = lastWallMs else { return false }

        let mediaAdvance = mediaMs - previousMedia
        if mediaAdvance < 0 { return true }

        let wallDelta = min(Self.maximumExpectedAdvance, max(0, wallMs - previousWall))
        let expected = playing ? wallDelta : 0
        let tolerance = playing
            ? max(Self.minimumTolerance, Self.toleranceFraction * wallDelta)
            : Self.minimumTolerance
        return mediaAdvance - expected > tolerance
    }
}
