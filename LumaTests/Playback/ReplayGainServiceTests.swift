// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Darwin
@testable import Luma

/// One set of inputs for `ReplayGainService.computeGain`. Every field starts at the
/// app's default (enabled, track mode, no pre-amp, clipping protection on, no tags),
/// so a test only spells out what it cares about.
private struct GainScenario {
    var isOn = true
    var gainMode: ReplayGainMode = .track
    var boost: Double = 0
    var guardsClipping = true
    var trackDB: Double?
    var trackMax: Double?
    var albumDB: Double?
    var albumMax: Double?
    var offsetDB: Double?
    var defaultDB: Double?

    /// The gain, in dB, the service resolves for this scenario.
    var decibels: Float {
        let resolved = ReplayGainService.computeGain(
            enabled: isOn,
            mode: gainMode,
            preAmp: boost,
            preventClipping: guardsClipping,
            trackGain: trackDB,
            trackPeak: trackMax,
            albumGain: albumDB,
            albumPeak: albumMax,
            baseGain: offsetDB,
            fallbackGain: defaultDB
        )
        return resolved
    }
}

/// True when `value` is within 0.01 dB of `target`.
private func isNear(_ value: Float, _ target: Float) -> Bool {
    let tolerance: Float = 0.01
    return abs(value - target) < tolerance
}

@Suite("ReplayGainService.computeGain")
struct ReplayGainServiceComputeGainTests {

    @Test("Turning ReplayGain off yields 0 dB even when tags are present")
    func switchedOffIsSilentOnGain() {
        #expect(GainScenario(isOn: false, trackDB: -6).decibels == 0.0)
    }

    @Test("Missing tags yield 0 dB and the pre-amp stays out")
    func untaggedTrackIgnoresPreAmp() {
        #expect(GainScenario(boost: 6).decibels == 0.0)
    }

    @Test("Track mode picks the track tag")
    func trackModePicksTrackTag() {
        let scenario = GainScenario(gainMode: .track, trackDB: -6, albumDB: -3)
        #expect(isNear(scenario.decibels, -6.0))
    }

    @Test("Album mode picks the album tag")
    func albumModePicksAlbumTag() {
        let scenario = GainScenario(gainMode: .album, trackDB: -6, albumDB: -3)
        #expect(isNear(scenario.decibels, -3.0))
    }

    @Test("Pre-amp is summed with the chosen tag")
    func preAmpSumsWithTag() {
        // -6 dB of track gain lifted by +3 dB of pre-amp
        #expect(isNear(GainScenario(boost: 3, trackDB: -6).decibels, -3.0))
    }

    @Test("A base gain, when given, is summed with the chosen tag")
    func baseOffsetSumsWithTag() {
        // -6 dB of track gain plus a +2 dB base offset
        #expect(isNear(GainScenario(trackDB: -6, offsetDB: 2).decibels, -4.0))
    }

    @Test("The fallback gain steps in when the chosen mode has no tag")
    func fallbackCoversMissingTag() {
        // Track mode without a track tag drops to the fallback value.
        #expect(isNear(GainScenario(gainMode: .track, defaultDB: -4).decibels, -4.0))
    }

    @Test("Pre-amp also applies on top of a lone fallback gain")
    func preAmpStacksOnFallback() {
        // A fallback value counts as real gain data, so the +2 dB pre-amp
        // does apply on top of it.
        #expect(isNear(GainScenario(boost: 2, defaultDB: -4).decibels, -2.0))
    }

    @Test("Clipping protection limits the boost using the peak")
    func clippingGuardLimitsBoost() {
        // A +6 dB boost on a track peaking at 0.7 would clip. The loudest safe
        // gain is 1 / 0.7 ≈ 1.4286 linear, i.e. about +3.1 dB.
        var scenario = GainScenario(trackDB: 6, trackMax: 0.7)
        scenario.guardsClipping = true
        let limited = scenario.decibels
        scenario.guardsClipping = false
        let unlimited = scenario.decibels
        #expect(limited < unlimited)

        let safeCeiling = 20.0 * log10(1.0 / 0.7)
        #expect(abs(Double(limited) - safeCeiling) < 0.02)
    }

    @Test("Without clipping protection the whole boost goes through")
    func noClippingGuardKeepsBoost() {
        let scenario = GainScenario(guardsClipping: false, trackDB: 6, trackMax: 0.7)
        #expect(isNear(scenario.decibels, 6.0))
    }

    @Test("Huge cuts bottom out at -80 dB because of the 0.0001 linear floor")
    func hugeCutHitsLinearFloor() {
        // The linear amplitude never drops below 0.0001 before going back to dB,
        // and 20 · log10(0.0001) is -80 dB.
        #expect(isNear(GainScenario(trackDB: -200).decibels, -80.0))
    }

    @Test("The result never exceeds +24 dB")
    func resultCappedAtPlus24() {
        #expect(GainScenario(guardsClipping: false, trackDB: 100).decibels == 24.0)
    }

    @Test("Album mode without an album tag uses the fallback gain")
    func albumModeWithoutTagUsesFallback() {
        let scenario = GainScenario(gainMode: .album, albumDB: nil, defaultDB: -5)
        #expect(isNear(scenario.decibels, -5.0))
    }

    @Test("A 0 dB pre-amp leaves the track tag untouched")
    func neutralPreAmpKeepsTag() {
        #expect(isNear(GainScenario(boost: 0, trackDB: -8.5).decibels, -8.5))
    }
}
