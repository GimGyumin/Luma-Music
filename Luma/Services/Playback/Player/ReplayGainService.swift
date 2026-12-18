// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import AVFoundation
import AudioStreaming
import OSLog

/// Owns the EQ unit that applies loudness normalisation on the AVAudioEngine path, and hosts the
/// static entry points the player uses to work out how much gain a track should get.
actor ReplayGainService {
    private var gainUnit = AVAudioUnitEQ()
    private var attachedToGraph = false

    func attach(to graph: (any AudioGraphHosting)?) {
        guard let graph, !attachedToGraph else { return }
        graph.attach(node: gainUnit)
        attachedToGraph = true
    }

    /// The old unit died with the previous audio graph; build a fresh one and attach it again.
    func resetAfterMediaServicesReset(graph: (any AudioGraphHosting)?) {
        attachedToGraph = false
        gainUnit = AVAudioUnitEQ()
        attach(to: graph)
    }

    /// Plan used when there is no track to measure: no gain, no tag, no limiting.
    private nonisolated static let untouchedPlan = ReplayGainPlan(
        gainDB: 0, source: .none, clippingPrevented: false, peak: nil
    )

    /// Everything known about the gain for `track`: the value to apply, which tag supplied it,
    /// and whether the peak limit lowered it.
    nonisolated static func plan(track: DisplayableSong?, config: ReplayGainConfig) -> ReplayGainPlan {
        guard let song = track else { return untouchedPlan }
        return resolvedPlan(
            config,
            track: (gain: song.replayGainTrackGain, peak: song.replayGainTrackPeak),
            album: (gain: song.replayGainAlbumGain, peak: song.replayGainAlbumPeak),
            base: song.replayGainBaseGain,
            fallback: song.replayGainFallbackGain
        )
    }

    func apply(gainDB: Float, authority: PlaybackAuthority, context: PlaybackContext) {
        authority.commit(ifCurrent: context) { gainUnit.globalGain = gainDB }
    }

    nonisolated static func gainState(track: DisplayableSong?, config: ReplayGainConfig) -> PlaybackGainState {
        var summary = PlaybackGainState(enabled: config.enabled)
        guard let track else { return summary }
        let computed = plan(track: track, config: config)
        summary.hasMetadata = computed.source != .none
        summary.requestedDB = computed.gainDB
        summary.source = computed.source
        summary.clippingPrevented = computed.clippingPrevented
        return summary
    }

    // MARK: - Gain computation (pure, static, testable)

    /// Gain in dB for raw setting values and a song's ReplayGain fields; 0 when normalisation is
    /// off or no usable tag exists, so the audio plays unchanged.
    /// Kept with this flat signature for existing callers; `ReplayGainNormalization` holds the
    /// actual rules and also reports where the value came from.
    nonisolated static func computeGain(
        enabled: Bool,
        mode: ReplayGainMode,
        preAmp: Double,
        preventClipping: Bool,
        trackGain: Double?,
        trackPeak: Double?,
        albumGain: Double?,
        albumPeak: Double?,
        baseGain: Double?,
        fallbackGain: Double?
    ) -> Float {
        let settings = ReplayGainConfig(enabled: enabled, mode: mode, preAmp: preAmp, preventClipping: preventClipping)
        return resolvedPlan(
            settings,
            track: (gain: trackGain, peak: trackPeak),
            album: (gain: albumGain, peak: albumPeak),
            base: baseGain,
            fallback: fallbackGain
        ).gainDB
    }

    /// Single bridge from grouped inputs to `ReplayGainNormalization.plan`.
    private nonisolated static func resolvedPlan(
        _ settings: ReplayGainConfig,
        track: (gain: Double?, peak: Double?),
        album: (gain: Double?, peak: Double?),
        base: Double?,
        fallback: Double?
    ) -> ReplayGainPlan {
        ReplayGainNormalization.plan(
            enabled: settings.enabled,
            mode: settings.mode,
            preAmp: settings.preAmp,
            preventClipping: settings.preventClipping,
            trackGain: track.gain,
            trackPeak: track.peak,
            albumGain: album.gain,
            albumPeak: album.peak,
            baseGain: base,
            fallbackGain: fallback
        )
    }
}
