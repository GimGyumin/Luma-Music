// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Observation

/// Which gain tag to prefer when computing ReplayGain.
nonisolated enum ReplayGainMode: String, CaseIterable, Sendable, Codable {
    case track
    case album
}

/// An immutable copy of the ReplayGain preferences. Taken on the main actor from
/// `ReplayGainSettings` so the values can travel into the player's actor.
nonisolated struct ReplayGainConfig: Sendable, Equatable {
    let enabled: Bool
    let mode: ReplayGainMode
    let preAmp: Double
    let preventClipping: Bool
}

/// The user's ReplayGain preferences, stored in UserDefaults.
/// Observable so Settings reflects edits immediately; AppContainer owns the instance, and services
/// read a `ReplayGainConfig` copy through `MainActor.run`.
@Observable
@MainActor
final class ReplayGainSettings {
    // MARK: - Storage (observation ignored)

    @ObservationIgnored private var storedEnabled: Bool
    @ObservationIgnored private var storedMode: ReplayGainMode
    @ObservationIgnored private var storedPreAmp: Double
    @ObservationIgnored private var storedPreventClipping: Bool

    // MARK: - Visible properties (manual observation hooks)

    var enabled: Bool {
        get { access(keyPath: \.enabled); return storedEnabled }
        set {
            withMutation(keyPath: \.enabled) { storedEnabled = newValue }
            UserDefaults.standard.set(newValue, forKey: Self.enabledKey)
        }
    }

    var mode: ReplayGainMode {
        get { access(keyPath: \.mode); return storedMode }
        set {
            withMutation(keyPath: \.mode) { storedMode = newValue }
            UserDefaults.standard.set(newValue.rawValue, forKey: Self.modeKey)
        }
    }

    var preAmp: Double {
        get { access(keyPath: \.preAmp); return storedPreAmp }
        set {
            let bounded = Self.boundedPreAmp(newValue)
            withMutation(keyPath: \.preAmp) { storedPreAmp = bounded }
            UserDefaults.standard.set(bounded, forKey: Self.preAmpKey)
        }
    }

    var preventClipping: Bool {
        get { access(keyPath: \.preventClipping); return storedPreventClipping }
        set {
            withMutation(keyPath: \.preventClipping) { storedPreventClipping = newValue }
            UserDefaults.standard.set(newValue, forKey: Self.preventClippingKey)
        }
    }

    // MARK: - Defaults, bounds & keys

    nonisolated static let defaultMode: ReplayGainMode = .track
    nonisolated static let defaultPreAmp: Double = 0
    nonisolated static let defaultPreventClipping: Bool = true
    nonisolated static let minPreAmp: Double = -15
    nonisolated static let maxPreAmp: Double = 15

    nonisolated private static let enabledKey = "luma.replayGain.enabled"
    nonisolated private static let modeKey = "luma.replayGain.mode"
    nonisolated private static let preAmpKey = "luma.replayGain.preAmp"
    nonisolated private static let preventClippingKey = "luma.replayGain.preventClipping"

    // MARK: - Derived

    /// A sendable copy of the current values, for handing to actor-isolated code.
    var config: ReplayGainConfig {
        ReplayGainConfig(enabled: storedEnabled, mode: storedMode,
                         preAmp: storedPreAmp, preventClipping: storedPreventClipping)
    }

    // MARK: - Init

    init() {
        Self.registerDefaults()
        let persisted = Self.persistedConfig()
        storedEnabled = persisted.enabled
        storedMode = persisted.mode
        storedPreAmp = persisted.preAmp
        storedPreventClipping = persisted.preventClipping
    }

    nonisolated static func registerDefaults() {
        let fallbacks: [String: Any] = [
            enabledKey: false,
            modeKey: ReplayGainMode.track.rawValue,
            preAmpKey: 0.0,
            preventClippingKey: true,
        ]
        UserDefaults.standard.register(defaults: fallbacks)
    }

    /// Picks up values that the in-app Settings screen wrote straight to UserDefaults.
    func reloadFromDefaults() {
        withMutation(keyPath: \.enabled) {
            withMutation(keyPath: \.mode) {
                withMutation(keyPath: \.preAmp) {
                    withMutation(keyPath: \.preventClipping) {
                        adoptPersistedValues()
                    }
                }
            }
        }
    }

    private func adoptPersistedValues() {
        let persisted = Self.persistedConfig()
        storedEnabled = persisted.enabled
        storedMode = persisted.mode
        storedPreAmp = persisted.preAmp
        storedPreventClipping = persisted.preventClipping
    }

    /// Reads all four preferences, substituting the defaults for anything missing or unreadable
    /// and keeping the pre-amp inside its bounds.
    private nonisolated static func persistedConfig() -> ReplayGainConfig {
        let store = UserDefaults.standard
        let modeName = store.string(forKey: modeKey) ?? ""
        let clippingFlag: Bool
        if store.object(forKey: preventClippingKey) == nil {
            clippingFlag = defaultPreventClipping
        } else {
            clippingFlag = store.bool(forKey: preventClippingKey)
        }
        return ReplayGainConfig(
            enabled: store.bool(forKey: enabledKey),
            mode: ReplayGainMode(rawValue: modeName) ?? defaultMode,
            preAmp: boundedPreAmp(storedDouble(forKey: preAmpKey) ?? defaultPreAmp),
            preventClipping: clippingFlag
        )
    }

    private nonisolated static func boundedPreAmp(_ value: Double) -> Double {
        max(minPreAmp, min(maxPreAmp, value))
    }

    /// Doubles can come back as an NSNumber or as a String, depending on who wrote them.
    private nonisolated static func storedDouble(forKey key: String) -> Double? {
        let raw = UserDefaults.standard.object(forKey: key)
        if let number = raw as? NSNumber { return number.doubleValue }
        guard let text = raw as? String else { return nil }
        return Double(text)
    }
}
