// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

nonisolated enum QuickConnectActivityPhase: String, Codable, Hashable, Sendable {
    case waiting
    case verifying
    case signingIn
    case signedIn
    case expired
    case failed

    var isTerminal: Bool {
        self == .signedIn || self == .expired || self == .failed
    }
}

/// Platform-neutral presentation of a Quick Connect request.
///
/// The code is the short-lived code the server itself displays for approval.
/// The session secret, access token and account credentials never enter this
/// payload. Status strings are localized by the app because the widget
/// extension has no string catalogue of its own.
nonisolated struct QuickConnectActivitySnapshot: Codable, Hashable, Sendable {
    var code: String
    var phase: QuickConnectActivityPhase
    var status: String
    var detail: String?
    var codeAccessibilityLabel: String? = nil
    /// Local safety deadline only. Jellyfin does not publish an exact server
    /// expiry, so the widget never renders a countdown.
    var expiresAt: Date?
    /// Which code this content belongs to. A replacement code updates the same
    /// activity, so this lives in the content rather than the fixed attributes.
    var sessionID: String? = nil
    /// Shown by the widget once the content is stale (the code's deadline passed).
    var staleDetail: String? = nil

    var isTerminal: Bool {
        phase == .signedIn || phase == .expired || phase == .failed
    }
}

nonisolated enum QuickConnectLiveActivityDismissal: Sendable {
    case immediate
    case `default`
    case after(TimeInterval)
}

import ActivityKit

nonisolated struct QuickConnectActivityAttributes: ActivityAttributes {
    typealias ContentState = QuickConnectActivitySnapshot

    var serverName: String

    static let deepLink = URL(string: "luma://quick-connect")!
}
