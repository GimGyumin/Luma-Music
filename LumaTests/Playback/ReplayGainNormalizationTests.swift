// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Testing
@testable import Luma

@Suite("ReplayGain normalization plan")
struct ReplayGainNormalizationTests {

    private func plan(
        enabled: Bool = true,
        mode: ReplayGainMode = .track,
        preAmp: Double = 0,
        preventClipping: Bool = true,
        trackGain: Double? = nil,
        trackPeak: Double? = nil,
        albumGain: Double? = nil,
        albumPeak: Double? = nil,
        baseGain: Double? = nil,
        fallbackGain: Double? = nil
    ) -> ReplayGainPlan {
        ReplayGainNormalization.plan(
            enabled: enabled, mode: mode, preAmp: preAmp, preventClipping: preventClipping,
            trackGain: trackGain, trackPeak: trackPeak, albumGain: albumGain, albumPeak: albumPeak,
            baseGain: baseGain, fallbackGain: fallbackGain)
    }

    @Test("The plan agrees with the historical gain for a plain tag")
    func plainTag() {
        let value = plan(trackGain: -6.5)
        #expect(abs(value.gainDB - (-6.5)) < 0.01)
        #expect(value.source == .track)
        #expect(!value.clippingPrevented)
    }

    @Test("No tags and no fallback plays untouched, without pre-amp")
    func noData() {
        let value = plan(preAmp: 6)
        #expect(value.gainDB == 0)
        #expect(value.source == ReplayGainSource.none)
    }

    @Test("Album mode reports album, and a fallback tag is never called album")
    func sourceReporting() {
        let album = plan(mode: .album, albumGain: -3)
        #expect(album.source == .album)
        let fallback = plan(mode: .album, fallbackGain: -4)
        #expect(fallback.source == .fallback)
        #expect(abs(fallback.gainDB - (-4)) < 0.01)
    }

    @Test("Peak limiting lowers a boost and says so")
    func peakLimiting() {
        let limited = plan(trackGain: 6, trackPeak: 0.7)
        #expect(limited.clippingPrevented)
        #expect(abs(Double(limited.gainDB) - 20 * log10(1 / 0.7)) < 0.02)
        #expect(limited.peak == 0.7)
        #expect(!plan(preventClipping: false, trackGain: 6, trackPeak: 0.7).clippingPrevented)
    }

    @Test("An attenuation is never limited")
    func attenuationUntouched() {
        let value = plan(trackGain: -9, trackPeak: 0.95)
        #expect(abs(value.gainDB - (-9)) < 0.01)
        #expect(!value.clippingPrevented)
    }

    @Test("The other mode's peak still bounds the output when the selected one is missing")
    func peakFallbackAcrossModes() {
        // Track mode with a track gain but only an album peak recorded.
        let trackMode = plan(mode: .track, trackGain: 9, albumPeak: 0.5)
        #expect(trackMode.clippingPrevented)
        #expect(abs(Double(trackMode.gainDB) - 20 * log10(1 / 0.5)) < 0.02)
        // Album mode with an album gain but only a track peak recorded.
        let albumMode = plan(mode: .album, trackPeak: 0.5, albumGain: 9)
        #expect(albumMode.clippingPrevented)
        #expect(abs(Double(albumMode.gainDB) - 20 * log10(1 / 0.5)) < 0.02)
    }

    @Test("A fallback gain has no published peak and is therefore not limited")
    func fallbackHasNoPeak() {
        let value = plan(trackGain: nil, trackPeak: 0.2, fallbackGain: 6)
        #expect(value.source == .fallback)
        #expect(!value.clippingPrevented)
        #expect(abs(value.gainDB - 6) < 0.01)
    }

    @Test("A zero or negative peak is not used as a limit")
    func invalidPeak() {
        let value = plan(trackGain: 6, trackPeak: 0)
        #expect(!value.clippingPrevented)
        #expect(abs(value.gainDB - 6) < 0.01)
    }

    @Test("Extreme values stay inside the audio unit's range")
    func clamping() {
        #expect(plan(trackGain: 100).gainDB == 24)
        #expect(abs(plan(trackGain: -200).gainDB - (-80)) < 0.01)
    }

    @Test("Disabled plans report nothing applied")
    func disabled() {
        let value = plan(enabled: false, trackGain: -6)
        #expect(value.gainDB == 0)
        #expect(value.source == ReplayGainSource.none)
    }
}
