// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Public-API limits, shared by transport policy and the current-playback display.
/// AVPlayer volume preserves its native decoding/output path, but cannot amplify above unity.
nonisolated struct EngineCapabilities: Sendable, Equatable {
    let native: Bool
    let wirelessRoute: Bool
    var stereoBluetoothOutput = false
    var routeAllowsPCMMixing: Bool { !wirelessRoute || stereoBluetoothOutput }
    var supportsGainBoost: Bool { !native }
    var supportsOverlappingCrossfade: Bool { !native && routeAllowsPCMMixing }

    func appliedGainDB(requested: Float) -> Float {
        guard requested.isFinite else { return 0 }
        return supportsGainBoost ? requested : min(0, requested)
    }
    func nativeGainMultiplier(requested: Float) -> Float {
        pow(10, appliedGainDB(requested: requested) / 20)
    }
}

nonisolated struct PlaybackGainState: Sendable, Equatable {
    enum Status: String, Sendable {
        case disabled = "Off"
        case noMetadata = "No ReplayGain tags"
        case applied = "Applied"
        case nativeBoostUnavailable = "Positive gain unavailable on this playback path"
    }
    var enabled = false
    var hasMetadata = false
    var requestedDB: Float = 0
    /// Which tag produced `requestedDB`. Presented so a fallback tag is never mistaken for a
    /// measured track/album value.
    var source: ReplayGainSource = .none
    /// True when the peak limit lowered the gain instead of clipping the output.
    var clippingPrevented = false
    func status(capabilities: EngineCapabilities) -> Status {
        guard enabled else { return .disabled }
        guard hasMetadata else { return .noMetadata }
        return !capabilities.supportsGainBoost && requestedDB > 0 ? .nativeBoostUnavailable : .applied
    }
}
