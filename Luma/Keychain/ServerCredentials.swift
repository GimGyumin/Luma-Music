// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// Secret part of a server connection. Instances are only ever written to the Keychain.
nonisolated struct ServerCredentials: Codable, Sendable {
    let password: String
    /// Token issued by Jellyfin Quick Connect. Only consulted for Jellyfin servers when the user
    /// signed in without a password; it is kept here next to the Jellyfin token copy.
    let jellyfinAccessToken: String?
    /// Extra HTTP headers sent with every request, such as Cloudflare Access tokens. They are
    /// secrets: nothing logs them and nothing stores them anywhere but the Keychain.
    let customHeaders: [String: String]

    init(
        password secret: String,
        customHeaders headers: [String: String],
        jellyfinAccessToken quickConnectToken: String? = nil
    ) {
        password = secret
        customHeaders = headers
        jellyfinAccessToken = quickConnectToken
    }

    /// Keychain account under which a server's credentials are stored.
    static func keychainKey(for serverId: UUID) -> String {
        "luma.server." + serverId.uuidString
    }

    fileprivate static let redactedSummary =
        "ServerCredentials(password: [REDACTED], jellyfinAccessToken: [REDACTED], customHeaders: [REDACTED])"
}

extension ServerCredentials: CustomStringConvertible, CustomDebugStringConvertible {
    var description: String { Self.redactedSummary }
    var debugDescription: String { Self.redactedSummary }
}
