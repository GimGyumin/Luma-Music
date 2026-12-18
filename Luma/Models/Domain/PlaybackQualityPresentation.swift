// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// The quality of one song's delivered audio. `kind` is nil when no label applies.
nonisolated struct DecidedPlaybackQuality: Equatable, Sendable {
    let trackID: String
    let kind: AudioQualityKind?
}

/// Single presentation rule for the quality label shown in every player surface.
///
/// The label is not drawn from catalog metadata: it is decided once the engine is
/// playing the song and the decoder has reported what it received, so it does not
/// appear first and then change.
@MainActor
enum PlaybackQualityPresentation {
    private static let lossyCodecs: Set<String> = ["AAC", "MP3", "Opus", "E-AC-3", "AC-3"]

    /// What the same song can also be played as, when that is more than `delivered`.
    static func betterAvailable(than delivered: AudioQualityKind, catalog: DisplayableSong?) -> String? {
        if case .lossless = delivered, let catalog, case .hiResLossless = AudioQualityClassifier.classify(catalog) {
            return String(localized: "This song can play in Hi-Res Lossless.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        }
        return nil
    }

    /// Records the quality of what is playing now. Does nothing until audio is playing.
    static func decide(_ state: PlayerState, decodedCodec: String?) {
        guard state.playbackState == .playing, !state.isLiveStream, let track = state.currentTrack else { return }
        let kind = AudioQualityClassifier.displayablePlaybackQuality(
            for: state.currentPlaybackTrack ?? track,
            isExpensive: false,
            // A lossy file of a lossless catalog entry carries no transcode marker.
            isTranscoding: state.isDeliveringTranscodedAudio || decodedCodec.map(lossyCodecs.contains) == true
        )
        let decided = DecidedPlaybackQuality(trackID: track.id, kind: kind)
        if state.decidedQuality != decided { state.decidedQuality = decided }
    }

    /// The label to show: only a decision made for the visible song.
    static func quality(for state: PlayerState?) -> AudioQualityKind? {
        guard let state, !state.isLiveStream, let decided = state.decidedQuality,
              decided.trackID == state.currentTrack?.id else { return nil }
        return decided.kind
    }
}
