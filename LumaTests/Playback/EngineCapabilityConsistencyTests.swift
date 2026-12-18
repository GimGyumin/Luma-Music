// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import Luma

@MainActor
@Suite(.serialized)
struct EngineCapabilityConsistencyTests {
    private let config = ReplayGainConfig(enabled: true, mode: .track, preAmp: 0, preventClipping: true)

    @Test func nativeGainAttenuatesWithoutClaimingUnsupportedBoost() {
        let native = EngineCapabilities(native: true, wirelessRoute: false)
        let pcm = EngineCapabilities(native: false, wirelessRoute: false)
        #expect(abs(native.nativeGainMultiplier(requested: -6) - 0.501187) < 0.000001)
        #expect(native.nativeGainMultiplier(requested: 6) == 1)
        #expect(pcm.appliedGainDB(requested: 6) == 6)
        let boosted = PlaybackGainState(enabled: true, hasMetadata: true, requestedDB: 6)
        #expect(boosted.status(capabilities: native) == .nativeBoostUnavailable)
        #expect(boosted.status(capabilities: pcm) == .applied)
        #expect(PlaybackGainState(enabled: true).status(capabilities: native) == .noMetadata)
    }

    @Test func gainAndFadeUseIndependentVolumeFactors() async throws {
        let f = try PlaybackFixture()
        let url = try #require(Bundle(for: TestBundleMarker.self).url(forResource: "SilentMP3", withExtension: "mp3"))
        await f.player.installNativeSource(url)
        await f.player.setEngineVolume(0.8)
        let track = DisplayableSong(id: "gain", title: "Gain", duration: 20, replayGainTrackGain: -6)
        let context = await f.player.playbackContext
        await f.player.applyReplayGain(track: track, config: config, context: context)
        #expect(abs(f.player.systemEngine.volume - 0.8 * 0.501187) < 0.00001)
        await f.player.setEngineVolume(0.4)
        #expect(abs(f.player.systemEngine.volume - 0.4 * 0.501187) < 0.00001)
        #expect(abs(await f.player.engineVolume() - 0.4) < 0.00001)
        await f.player.applyReplayGain(track: nil, config: config, context: context)
        #expect(abs(f.player.systemEngine.volume - 0.4) < 0.00001)
        await f.player.stop()
    }

    @Test func bothEnginesShareFadeRoutePolicy() {
        for native in [false, true] {
            #expect(EngineCapabilities(native: native, wirelessRoute: false).supportsOverlappingCrossfade == !native)
            #expect(!EngineCapabilities(native: native, wirelessRoute: true).supportsOverlappingCrossfade)
            let stereoBluetooth = EngineCapabilities(native: native, wirelessRoute: true, stereoBluetoothOutput: true)
            #expect(stereoBluetooth.supportsOverlappingCrossfade == !native)
            #expect(stereoBluetooth.wirelessRoute)
        }
    }

    @Test func pauseRejectsLateGainWrites() async throws {
        let f = try PlaybackFixture()
        let context = await f.player.playbackContext
        await f.player.pause()
        let volume = await f.player.engineVolume()
        await f.player.applyReplayGain(track: DisplayableSong(id: "old", title: "Old", duration: 20, replayGainTrackGain: -20), config: config, context: context)
        #expect(await f.player.playbackGain.requestedDB == 0)
        #expect(await f.player.engineVolume() == volume)
        await f.player.stop()
    }
}

private final class TestBundleMarker {}

private extension PlayerService {
}
