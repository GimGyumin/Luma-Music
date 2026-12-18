// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// Sends one HTTP request to ListenBrainz and returns the body with its HTTP response.
///
/// This is independent of SwiftSonic's transport: ListenBrainz traffic goes straight through
/// URLSession, with none of the Subsonic request handling.
protocol ListenBrainzTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// Production transport. It owns its own URLSession (instead of `.shared`) so the 30-second
/// request and resource timeouts apply to ListenBrainz calls only.
nonisolated struct URLSessionListenBrainzTransport: ListenBrainzTransport {
    private let urlSession: URLSession

    init() {
        urlSession = URLSession(configuration: Self.timeoutConfiguration())
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (payload, metadata) = try await urlSession.data(for: request)
        if let httpMetadata = metadata as? HTTPURLResponse {
            return (payload, httpMetadata)
        }
        throw URLError(.badServerResponse)
    }

    private static func timeoutConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 30
        return configuration
    }
}
