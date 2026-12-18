// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Observation
import SwiftSonic

/// What the playback UI shows, written only by PlayerService (through `MainActor.run`).
/// The mini player, full player, Now Playing integration and CarPlay all read this one object;
/// no other copy of playback state exists.
@Observable
@MainActor
final class PlayerState {
    var currentTrack: DisplayableSong?
    /// The file actually playing when an alternate version was chosen; `currentTrack` keeps the
    /// identity the user sees.
    var currentPlaybackTrack: DisplayableSong?
    var queue: [DisplayableSong] = [] { didSet { queueRevision &+= 1 } }
    private(set) var queueRevision: UInt64 = 0
    var currentIndex: Int = 0
    var playbackState: PlaybackState = .idle {
        // A sample taken before a pause would count the paused time as played.
        didSet { if playbackState == .playing, oldValue != .playing { positionSample = nil } }
    }
    var position: TimeInterval = 0
    /// Host time (`CACurrentMediaTime`) at which the engine reported `position`.
    /// Only readers that extrapolate, such as lyrics, need it.
    struct PositionSample: Equatable, Sendable { let position: TimeInterval; let hostTime: Double }
    @ObservationIgnored var positionSample: PositionSample?
    /// Bumped when the same track starts over from the top (looping) rather than changing.
    var trackRestartRevision: UInt64 = 0
    /// While set, the displayed time holds at this target until the engine confirms the seek,
    /// for local files and remote streams alike.
    var pendingSeekPosition: TimeInterval?
    var duration: TimeInterval = 0
    /// Whether the current engine and format can seek. Having a duration is not enough: some
    /// streamed formats report one and still cannot seek.
    var isSeekable: Bool = false
    var repeatMode: RepeatMode = .off
    var isShuffled: Bool = false
    /// False when a restored track cannot be played (offline and only available by streaming).
    /// Normal playback sets it back to true.
    var isPlaybackAvailable: Bool = true
    /// The station being played in live-stream mode, or nil during queue playback.
    /// Starting `play(tracks:)` clears it, so radio and queue playback never overlap.
    var currentRadio: InternetRadioStation?
    /// Whether a radio station is the current source; shorthand for `currentRadio != nil`.
    var isLiveStream: Bool { currentRadio != nil }
    /// True while the stream is a lossy Subsonic transcode (mp3/opus/aac). Downloads, cached files,
    /// `format=raw` and matched originals report false.
    var isDeliveringTranscodedAudio: Bool = false
    /// The quality of the audio now playing, once it has been determined. See `PlaybackQualityPresentation`.
    var decidedQuality: DecidedPlaybackQuality?
    /// True during an audible blend of two songs (Crossfade or AutoMix).
    var isMixingTracks: Bool = false
    /// True for a session started from Smart Shuffle. Skips and pauses keep it; a new explicit
    /// play, radio, stop or cold launch clears it.
    var isSmartShuffleActive: Bool = false
    /// Stored preference: append a new Smart Shuffle batch automatically once 15 or fewer tracks
    /// remain. Loop mode and live streams suppress it.
    var isAutoExtendEnabled: Bool = UserDefaults.standard.bool(forKey: "luma.player.autoExtendEnabled")
    /// Index where auto-extended tracks begin, or nil if nothing was auto-extended this session.
    /// Tracks before it are the user's own choice (album, playlist, or the first Smart Shuffle
    /// batch); tracks from it onward came from auto-extend. Cleared by play(tracks:), playRadio()
    /// and stop().
    var originalQueueEndIndex: Int?

    // MARK: - Derived UI state

    /// Symbol shown on the queue button for the strongest active mode, or nil when none is on.
    /// Order: repeat one, repeat all, shuffle, Smart Shuffle.
    var queueModeBadge: String? {
        switch repeatMode {
        case .one: return "repeat.1"
        case .all: return "repeat"
        case .off: break
        }
        if isShuffled { return "shuffle" }
        return isSmartShuffleActive ? "sparkles" : nil
    }
}
