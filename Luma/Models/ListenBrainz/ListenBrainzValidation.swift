// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// Outcome of asking the server whether a user token is accepted (`/1/validate-token`).
nonisolated struct ListenBrainzValidation: Sendable {
    let isValid: Bool
    /// The account name the server associates with the token, when it reports one.
    let username: String?
}

/// Point-in-time view of the scrobbling setup, safe to hand across actors.
/// Kept apart from `ListenBrainzSnapshot`: scrobbling authenticates with a token,
/// recommendations only need a public username.
nonisolated struct ScrobblingSnapshot: Equatable, Sendable {
    let isEnabled: Bool
    /// Account name reported by the token check; kept in the Keychain so it can be shown after relaunch.
    let username: String?
    let serverRootURL: String
    let validationStatus: ValidationStatus
}

/// Local shape check for ListenBrainz usernames, shared by the client and the settings screen.
///
/// A username passes when it is 1 to 40 characters long and every scalar is an ASCII letter,
/// an ASCII digit, an underscore or a hyphen.
nonisolated enum ListenBrainzUsernameRule {
    static func accepts(_ candidate: String) -> Bool {
        guard (1...40).contains(candidate.count) else { return false }
        return candidate.unicodeScalars.allSatisfy { isPermittedScalar($0) }
    }

    private static func isPermittedScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "a"..."z", "A"..."Z", "0"..."9", "_", "-":
            return true
        default:
            return false
        }
    }
}
