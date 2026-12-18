// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Observation
import Testing
@testable import Luma

@Suite("Streaming settings")
@MainActor
struct StreamingSettingsTests {
    private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let suite = "StreamingSettingsTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try body(defaults)
    }

    @Test func losslessSelectionIsUsedOnAnUnlimitedNetwork() throws {
        try withDefaults { defaults in
            let settings = StreamingSettings(defaults: defaults)
            settings.wifiFormat = .flacOriginal
            #expect(settings.formatForCurrentNetwork(isLimited: false) == .flacOriginal)
        }
    }

    @Test @MainActor func manualPlaybackRoutePersistsAndReloads() throws {
        let suite = "LumaRouteTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = StreamingSettings(defaults: defaults)
        #expect(settings.jellyfinRoute == .automatic)
        settings.adaptiveCeiling = .aac128
        settings.jellyfinRoute = .directPlay
        #expect(settings.adaptiveCeiling == nil)
        #expect(StreamingSettings(defaults: defaults).jellyfinRoute == .directPlay)
        // A lossless quality on either network blocks the lossy methods but keeps the choice.
        for route in [JellyfinPlaybackRoute.universal, .hls] {
            settings.jellyfinRoute = route
            #expect(settings.effectiveJellyfinRoute == route)
            settings.cellularFormat = .losslessCD
            #expect(settings.effectiveJellyfinRoute == .automatic)
            #expect(StreamingSettings(defaults: defaults).jellyfinRoute == route)
            settings.losslessAudioEnabled = false
            #expect(settings.effectiveJellyfinRoute == route)
            settings.losslessAudioEnabled = true
            settings.cellularFormat = .matchStream
        }
        defaults.set("originalFile", forKey: "luma.streaming.jellyfinRoute")
        settings.reloadFromDefaults()
        #expect(settings.jellyfinRoute == .originalFile)
        defaults.set("unknown", forKey: "luma.streaming.jellyfinRoute")
        #expect(StreamingSettings(defaults: defaults).jellyfinRoute == .automatic)
    }

    @Test func injectedDefaultsAreMigratedAndReloadPublishesQualityChanges() throws {
        let suite = "rc-settings-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("mp3_320", forKey: "luma.streaming.wifi")
        let settings = StreamingSettings(defaults: defaults)
        #expect(settings.wifiFormat == .aac256)
        #expect(defaults.string(forKey: "luma.streaming.wifi") == CacheFormat.aac256.rawValue)
        let changed = ObservationFlag()
        withObservationTracking {
            _ = settings.wifiFormat
            _ = settings.cellularFormat
            _ = settings.downloadFormat
        } onChange: {
            changed.mark()
        }
        defaults.set(CacheFormat.flacOriginal.rawValue, forKey: "luma.streaming.wifi")
        defaults.set(CacheFormat.aac128.rawValue, forKey: "luma.streaming.cellular")
        defaults.set(CacheFormat.aac256.rawValue, forKey: "luma.streaming.download")
        settings.reloadFromDefaults()
        #expect(changed.value)
        #expect(settings.wifiFormat == .flacOriginal)
        #expect(settings.cellularFormat == .aac128)
        #expect(settings.downloadFormat == .aac256)
    }
}

nonisolated private final class ObservationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var changed = false
    func mark() { lock.withLock { changed = true } }
    var value: Bool { lock.withLock { changed } }
}
