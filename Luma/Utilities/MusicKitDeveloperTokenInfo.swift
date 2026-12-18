// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// Unverified decode of a MusicKit developer JWT payload (`iat` / `exp`).
/// Signature is not checked — display / expiry warnings only.
enum MusicKitDeveloperTokenInfo: Sendable {
    struct Claims: Sendable, Equatable {
        var issuedAt: Date?
        var expiresAt: Date?
        var teamID: String?
    }

    /// Strips whitespace and an optional `Bearer ` prefix.
    static func sanitize(_ raw: String) -> String {
        var key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.lowercased().hasPrefix("bearer ") {
            key = String(key.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return key
    }

    static func parse(_ jwt: String) -> Claims? {
        let trimmed = sanitize(jwt)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        guard let payloadData = base64URLDecode(String(parts[1])) else { return nil }
        guard let json = try? JSONSerialization.jsonObject(with: payloadData) as? [String: Any] else {
            return nil
        }
        return Claims(
            issuedAt: date(from: json["iat"]),
            expiresAt: date(from: json["exp"]),
            teamID: json["iss"] as? String
        )
    }

    private static func date(from value: Any?) -> Date? {
        if let n = value as? NSNumber {
            return Date(timeIntervalSince1970: n.doubleValue)
        }
        if let i = value as? Int {
            return Date(timeIntervalSince1970: TimeInterval(i))
        }
        if let d = value as? Double {
            return Date(timeIntervalSince1970: d)
        }
        return nil
    }

    private static func base64URLDecode(_ string: String) -> Data? {
        var s = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let pad = 4 - s.count % 4
        if pad < 4 { s.append(String(repeating: "=", count: pad)) }
        return Data(base64Encoded: s)
    }
}
