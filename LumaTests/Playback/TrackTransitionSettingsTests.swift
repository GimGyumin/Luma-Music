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
struct TrackTransitionSettingsTests {
    @Test func defaultsToGaplessWithSixSecondCrossfadeAvailable() throws {
        try withDefaults { defaults in
            let settings = TrackTransitionSettings(defaults: defaults)
            #expect(settings.mode == .gapless)
            #expect(settings.crossfadeDuration == 6)
            #expect(settings.config.duration == 0)
            #expect(GaplessSettings(transitions: settings).isEnabled)
        }
    }

    @Test func queueButtonOffersAutoMixUnlessCrossfadeIsChosen() throws {
        try withDefaults { defaults in
            let settings = TrackTransitionSettings(defaults: defaults)
            for mode in [TrackTransitionMode.off, .gapless, .autoMix] {
                settings.mode = mode
                #expect(settings.queueBlendMode == .autoMix)
            }
            settings.mode = .crossfade
            #expect(settings.queueBlendMode == .crossfade)
            #expect(settings.isQueueBlendOn)
        }
    }

    @Test func queueButtonTurnsAutoMixOnAndRestoresTheEarlierChoice() throws {
        try withDefaults { defaults in
            let settings = TrackTransitionSettings(defaults: defaults)
            settings.mode = .off
            settings.toggleQueueBlend()
            #expect(settings.mode == .autoMix && settings.isQueueBlendOn)
            settings.toggleQueueBlend()
            #expect(settings.mode == .off)

            settings.mode = .gapless
            settings.toggleQueueBlend()
            #expect(settings.mode == .autoMix)
            // The earlier choice survives a relaunch.
            let relaunched = TrackTransitionSettings(defaults: defaults)
            relaunched.toggleQueueBlend()
            #expect(relaunched.mode == .gapless)

            settings.mode = .crossfade
            settings.toggleQueueBlend()
            #expect(settings.mode == .gapless && settings.queueBlendMode == .autoMix)
        }
    }

    @Test func preservesLegacyCrossfadeDurationAndAlbumPreference() throws {
        try withDefaults { defaults in
            defaults.set("4.5", forKey: "luma.crossfade.duration")
            defaults.set(false, forKey: "luma.crossfade.disableForGapless")
            defaults.set(true, forKey: GaplessSettings.enabledKey)

            let settings = TrackTransitionSettings(defaults: defaults)
            #expect(settings.mode == .crossfade)
            #expect(settings.crossfadeDuration == 4.5)
            #expect(settings.config.duration == 4.5)
            #expect(!settings.config.disableForGapless)
            #expect(!GaplessSettings(transitions: settings).isEnabled)
            #expect(defaults.string(forKey: TrackTransitionSettings.modeKey) == "crossfade")
        }
    }

    @Test func migratesLegacyHardCutWhenBothEffectsWereOff() throws {
        try withDefaults { defaults in
            defaults.set(0.0, forKey: "luma.crossfade.duration")
            defaults.set(false, forKey: GaplessSettings.enabledKey)

            let settings = TrackTransitionSettings(defaults: defaults)
            #expect(settings.mode == .off)
            #expect(settings.crossfadeDuration == 6)
            #expect(settings.config.duration == 0)
        }
    }

    @Test func allFourModesRestoreAndKeepDurationSeparate() throws {
        try withDefaults { defaults in
            let settings = TrackTransitionSettings(defaults: defaults)
            let gapless = GaplessSettings(transitions: settings)
            settings.crossfadeDuration = 9.5
            for mode in TrackTransitionMode.allCases {
                settings.mode = mode
                let restored = TrackTransitionSettings(defaults: defaults)
                #expect(restored.mode == mode)
                #expect(restored.crossfadeDuration == 9.5)
                #expect(restored.config.duration == (mode.overlapsTracks ? 9.5 : 0))
                #expect(gapless.isEnabled == (mode == .gapless))
            }
        }
    }

    @Test func clampsDurationAndReloadsExternalPreferences() throws {
        try withDefaults { defaults in
            let settings = TrackTransitionSettings(defaults: defaults)
            settings.crossfadeDuration = 20
            #expect(settings.crossfadeDuration == 12)
            settings.crossfadeDuration = -1
            #expect(settings.crossfadeDuration == 1)
            settings.crossfadeDuration = .infinity
            #expect(settings.crossfadeDuration == 6)

            defaults.set("autoMix", forKey: TrackTransitionSettings.modeKey)
            defaults.set(8.5, forKey: TrackTransitionSettings.crossfadeDurationKey)
            settings.reloadFromDefaults()
            #expect(settings.config.mode == .autoMix)
            #expect(settings.config.duration == 8.5)
        }
    }

    private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let name = "TrackTransitionSettingsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try body(defaults)
    }
}
