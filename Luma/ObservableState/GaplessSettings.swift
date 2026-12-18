// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// Sendable snapshot of the gapless preference for crossing actor boundaries.
/// Captured from `GaplessSettings` on the MainActor before entering `PlayerService`.
nonisolated struct GaplessConfig: Sendable, Equatable {
    let isEnabled: Bool

    static let `default` = GaplessConfig(isEnabled: true)
}

/// Gapless snapshot for callers using the existing playback service interface.
@MainActor
final class GaplessSettings {
    nonisolated static let defaultEnabled = true
    nonisolated static let enabledKey = "luma.gapless.enabled"

    private let transitions: TrackTransitionSettings
    var isEnabled: Bool { transitions.mode == .gapless }

    var config: GaplessConfig {
        GaplessConfig(isEnabled: isEnabled)
    }

    init(transitions: TrackTransitionSettings) {
        self.transitions = transitions
    }

    func reloadFromDefaults() {
        transitions.reloadFromDefaults()
    }
}
