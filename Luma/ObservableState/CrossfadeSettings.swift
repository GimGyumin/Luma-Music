// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Observation

nonisolated enum TrackTransitionMode: String, CaseIterable, Sendable {
    case off
    case gapless
    case crossfade
    case autoMix

    var overlapsTracks: Bool { self == .crossfade || self == .autoMix }
}

/// Immutable snapshot for the playback actor.
nonisolated struct CrossfadeConfig: Sendable, Equatable {
    let mode: TrackTransitionMode
    let duration: Double
    let disableForGapless: Bool

    init(duration: Double, disableForGapless: Bool, mode: TrackTransitionMode? = nil) {
        let mode = mode ?? (duration > 0 ? .crossfade : .off)
        self.mode = mode
        self.duration = mode.overlapsTracks ? duration : 0
        self.disableForGapless = disableForGapless
    }
}

/// The four modes share one stored selection, while duration is retained when switching modes.
@Observable
@MainActor
final class TrackTransitionSettings {
    static let shared = TrackTransitionSettings()

    nonisolated static let defaultMode = TrackTransitionMode.gapless
    nonisolated static let defaultDuration: Double = 6
    nonisolated static let minDuration: Double = 1
    nonisolated static let maxDuration: Double = 12

    nonisolated static let modeKey = "luma.trackTransition.mode"
    nonisolated static let crossfadeDurationKey = "luma.trackTransition.crossfadeDuration"
    nonisolated private static let legacyDurationKey = "luma.crossfade.duration"
    nonisolated private static let disableForGaplessKey = "luma.crossfade.disableForGapless"
    nonisolated static let restingModeKey = "luma.trackTransition.restingMode"
    nonisolated static let resetKeys = [
        modeKey, crossfadeDurationKey, legacyDurationKey, disableForGaplessKey, GaplessSettings.enabledKey,
        restingModeKey,
    ]

    private let defaults: UserDefaults
    private var selection: TrackTransitionMode
    private var savedDuration: Double
    private var preservesGaplessAlbums: Bool
    private var restingMode: TrackTransitionMode

    var mode: TrackTransitionMode {
        get { selection }
        set {
            guard selection != newValue else { return }
            selection = newValue
            defaults.set(newValue.rawValue, forKey: Self.modeKey)
            if !newValue.overlapsTracks, restingMode != newValue {
                restingMode = newValue
                defaults.set(newValue.rawValue, forKey: Self.restingModeKey)
            }
        }
    }

    /// What playback uses. While Hi-Res Lossless blocks blending, an AutoMix
    /// or Crossfade choice is kept but plays as the earlier Gapless/Off choice.
    func effectiveConfig(blendingBlocked: Bool) -> CrossfadeConfig {
        guard blendingBlocked, selection.overlapsTracks else { return config }
        return CrossfadeConfig(duration: savedDuration, disableForGapless: preservesGaplessAlbums, mode: restingMode)
    }

    // MARK: Queue button

    /// The blend the queue's transition button controls. As in Apple Music, it
    /// is Crossfade only while Crossfade is the chosen transition; with Gapless
    /// or Off it offers AutoMix.
    var queueBlendMode: TrackTransitionMode { selection == .crossfade ? .crossfade : .autoMix }

    var isQueueBlendOn: Bool { selection.overlapsTracks }

    /// Turns the queue button's blend on, or back to the last Gapless/Off choice.
    func toggleQueueBlend() {
        mode = isQueueBlendOn ? restingMode : .autoMix
    }

    var crossfadeDuration: Double {
        get { savedDuration }
        set {
            let duration = Self.clampDuration(newValue)
            guard savedDuration != duration else { return }
            savedDuration = duration
            defaults.set(duration, forKey: Self.crossfadeDurationKey)
        }
    }

    var disableForGapless: Bool {
        get { preservesGaplessAlbums }
        set {
            guard preservesGaplessAlbums != newValue else { return }
            preservesGaplessAlbums = newValue
            defaults.set(newValue, forKey: Self.disableForGaplessKey)
        }
    }

    var config: CrossfadeConfig {
        CrossfadeConfig(duration: savedDuration, disableForGapless: preservesGaplessAlbums, mode: selection)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = Self.loadPreferences(from: defaults)
        selection = stored.mode
        savedDuration = stored.duration
        preservesGaplessAlbums = stored.preservesAlbums
        restingMode = Self.loadRestingMode(from: defaults, mode: stored.mode)
    }

    private static func loadRestingMode(from defaults: UserDefaults, mode: TrackTransitionMode) -> TrackTransitionMode {
        if !mode.overlapsTracks { return mode }
        let stored = defaults.string(forKey: restingModeKey).flatMap(TrackTransitionMode.init(rawValue:))
        return stored.flatMap { $0.overlapsTracks ? nil : $0 } ?? defaultMode
    }

    nonisolated static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            legacyDurationKey: 0.0,
            disableForGaplessKey: true,
        ])
    }

    func reloadFromDefaults() {
        let stored = Self.loadPreferences(from: defaults)
        if selection != stored.mode { selection = stored.mode }
        if savedDuration != stored.duration { savedDuration = stored.duration }
        if preservesGaplessAlbums != stored.preservesAlbums { preservesGaplessAlbums = stored.preservesAlbums }
        let resting = Self.loadRestingMode(from: defaults, mode: stored.mode)
        if restingMode != resting { restingMode = resting }
    }

    private static func loadPreferences(from defaults: UserDefaults)
        -> (mode: TrackTransitionMode, duration: Double, preservesAlbums: Bool) {
        let legacyDuration = (defaults.object(forKey: legacyDurationKey) as? NSNumber)?.doubleValue
            ?? defaults.string(forKey: legacyDurationKey).flatMap(Double.init)
        let hasLegacyCrossfade = legacyDuration.map { $0.isFinite && $0 > 0 } ?? false
        let gapless = defaults.object(forKey: GaplessSettings.enabledKey) as? Bool ?? GaplessSettings.defaultEnabled
        let migratedMode: TrackTransitionMode = hasLegacyCrossfade ? .crossfade : (gapless ? .gapless : .off)
        let storedMode = defaults.string(forKey: modeKey)
        let mode = storedMode.flatMap(TrackTransitionMode.init(rawValue:)) ?? migratedMode
        let duration = clampDuration(
            (defaults.object(forKey: crossfadeDurationKey) as? NSNumber)?.doubleValue
                ?? (hasLegacyCrossfade ? legacyDuration : nil)
                ?? defaultDuration
        )
        if storedMode == nil { defaults.set(mode.rawValue, forKey: modeKey) }
        if defaults.object(forKey: crossfadeDurationKey) == nil { defaults.set(duration, forKey: crossfadeDurationKey) }
        return (mode, duration, defaults.object(forKey: disableForGaplessKey) as? Bool ?? true)
    }

    private static func clampDuration(_ seconds: Double) -> Double {
        seconds.isFinite ? min(max(seconds, minDuration), maxDuration) : defaultDuration
    }
}

typealias CrossfadeSettings = TrackTransitionSettings
