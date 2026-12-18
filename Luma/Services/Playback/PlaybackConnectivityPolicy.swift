// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import Foundation

/// Network-transition rules. A path change never reopens a stream by itself: it only lets a
/// stream that is already stalled or failed try again sooner, or wait instead of ending.
nonisolated enum PlaybackConnectivityPolicy {
    /// A stall or failure this soon after an interface change is blamed on the old connection.
    static let handoverWindow: TimeInterval = 90
    static let handoverStallThreshold: TimeInterval = 1.5
    /// How long a song that lost the network waits before it reports an error.
    static let reconnectLimit: TimeInterval = 60
    /// Pauses before each reopen attempt once the server is usable again.
    static let retryDelays: [TimeInterval] = [1, 2, 4, 8]
    /// A song change that starts this soon after any path change waits for the new link.
    static let songChangeGapWindow: TimeInterval = 15
    static let songChangeWaitLimit: TimeInterval = 10

    /// A usable link that is not the one in use before: back from offline, or another interface.
    static func isHandover(from old: PlaybackNetworkPath?, to new: PlaybackNetworkPath) -> Bool {
        guard let old, new.online else { return false }
        return !old.online || old.wifi != new.wifi || old.cellular != new.cellular
    }

    static func stallThreshold(externalPlayback: Bool, sinceHandover: TimeInterval?) -> TimeInterval {
        // An AirPlay receiver's own re-sync also follows a network change; keep its longer window.
        guard !externalPlayback, let sinceHandover, sinceHandover < handoverWindow else {
            return StreamContinuityPolicy.stallThreshold(externalPlayback: externalPlayback)
        }
        return handoverStallThreshold
    }

    /// Whether a failure comes from the connection rather than the media or the account.
    static func isConnectionFailure(_ failure: PlaybackFailure, serverUsable: Bool) -> Bool {
        switch failure.kind {
        case .network, .unknown: true
        // "Offline and not downloaded" is reported as unavailable media.
        case .missingMedia: !serverUsable && failure.domain == "Luma.Media"
        default: false
        }
    }

    /// Whether to hold the song for the network instead of ending it with an error.
    static func canWaitOut(_ failure: PlaybackFailure, serverUsable: Bool,
                           sinceHandover: TimeInterval?) -> Bool {
        guard isConnectionFailure(failure, serverUsable: serverUsable) else { return false }
        return !serverUsable || sinceHandover.map { $0 < handoverWindow } == true
    }
}
