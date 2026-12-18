// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

nonisolated enum ListenBrainzError: Error, Sendable {
    case invalidUsername
    case userNotFound
    case network(any Error)
    case decoding(any Error)
    case rateLimited(retryAfter: TimeInterval?)
    case httpError(statusCode: Int)
    case unauthorized
}

extension ListenBrainzError {
    /// A fixed, generic sentence for each case. It never contains the username, the token or
    /// the wrapped underlying error, so it is safe to print anywhere.
    fileprivate nonisolated var redactedSummary: String {
        switch self {
        case .invalidUsername: return "The username contains invalid characters."
        case .userNotFound: return "No ListenBrainz account uses this username."
        case .network: return "Couldn’t reach ListenBrainz. Check the connection and try again."
        case .decoding: return "Couldn’t read the response from ListenBrainz."
        case .unauthorized: return "ListenBrainz rejected the request."
        case .httpError(let status): return "ListenBrainz returned an error (\(status))."
        case .rateLimited(let wait):
            guard let wait else { return "Too many requests. Try again in a moment." }
            return "Too many requests. Try again in \(Int(wait)) seconds."
        }
    }

    /// Whether retrying later may succeed: connectivity problems, rate limiting and 5xx answers.
    nonisolated var isTransient: Bool {
        switch self {
        case .network, .rateLimited:
            return true
        case .httpError(let status):
            return status >= 500 && status <= 599
        case .invalidUsername, .userNotFound, .decoding, .unauthorized:
            return false
        }
    }
}

extension ListenBrainzError: LocalizedError {
    nonisolated var errorDescription: String? { redactedSummary }
}

// Printing the error (logs, crash reports, string interpolation) goes through these two,
// so they return the same redacted sentence instead of the synthesized dump of the case.
extension ListenBrainzError: CustomStringConvertible {
    nonisolated var description: String { redactedSummary }
}

extension ListenBrainzError: CustomDebugStringConvertible {
    nonisolated var debugDescription: String { redactedSummary }
}
