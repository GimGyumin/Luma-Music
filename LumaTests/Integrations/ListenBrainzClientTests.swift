// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
@testable import Luma

// MARK: - Test doubles

/// Answers every request through a caller-supplied closure.
private struct ClosureBackedLBTransport: ListenBrainzTransport {
    let respond: @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await respond(request)
    }
}

/// Should never be reached. Anything it throws would surface as `.network`,
/// so seeing a different error proves the client rejected the input locally.
private struct UnreachableLBTransport: ListenBrainzTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        throw URLError(URLError.Code.unknown)
    }
}

/// Comparable stand-in for `ListenBrainzError`, which carries non-Equatable payloads.
private nonisolated enum UsernameLookupFailure: Equatable, Sendable {
    case invalidUsername
    case userNotFound
    case network
    case decoding
    case rateLimited(TimeInterval?)
    case httpError(Int)
    case unauthorized

    init(_ error: ListenBrainzError) {
        switch error {
        case .invalidUsername: self = .invalidUsername
        case .userNotFound: self = .userNotFound
        case .network: self = .network
        case .decoding: self = .decoding
        case .rateLimited(let wait): self = .rateLimited(wait)
        case .httpError(let status): self = .httpError(status)
        case .unauthorized: self = .unauthorized
        }
    }
}

// MARK: - Helpers

// nonisolated: built inside the @Sendable transport closure.
private nonisolated func cannedUserResponse(_ statusCode: Int, headers: [String: String]? = nil) -> HTTPURLResponse {
    let endpoint = URL(string: "https://api.listenbrainz.org/1/user/test")!
    return HTTPURLResponse(url: endpoint, statusCode: statusCode, httpVersion: "HTTP/1.1", headerFields: headers)!
}

private func lookupClient(
    answering respond: @escaping @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)
) -> ListenBrainzClient {
    ListenBrainzClient(transport: ClosureBackedLBTransport(respond: respond))
}

private func lookupClient(status: Int, body: Data = Data(), headers: [String: String]? = nil) -> ListenBrainzClient {
    lookupClient { _ in (body, cannedUserResponse(status, headers: headers)) }
}

/// Runs a username lookup that is expected to fail and maps the failure.
/// Returns `nil` when the lookup succeeds; a foreign error is recorded as an issue.
private func lookupFailure(validating username: String, with client: ListenBrainzClient) async -> UsernameLookupFailure? {
    do {
        _ = try await client.validateUsername(username)
        Issue.record("validateUsername(_:) returned instead of throwing")
        return nil
    } catch let lbError as ListenBrainzError {
        return UsernameLookupFailure(lbError)
    } catch {
        Issue.record("Wanted a ListenBrainzError, received \(type(of: error)): \(error)")
        return nil
    }
}

// MARK: - validateUsername tests

@Suite("ListenBrainzClient — validateUsername")
struct ListenBrainzClientTests {

    @Test("existing user with listens is accepted")
    func acceptsUserWithListens() async throws {
        let client = lookupClient(status: 200, body: Data(#"{"payload":{"count":1234}}"#.utf8))
        let accepted = try await client.validateUsername("testuser")
        #expect(accepted == true)
    }

    @Test("existing user with zero listens is still accepted")
    func acceptsUserWithoutListens() async throws {
        let client = lookupClient(status: 200, body: Data(#"{"payload":{"count":0}}"#.utf8))
        let accepted = try await client.validateUsername("newuser")
        #expect(accepted == true)
    }

    @Test("a 200 carrying HTML instead of JSON maps to .decoding")
    func htmlBodyOnSuccessIsDecodingFailure() async {
        let client = lookupClient(status: 200, body: Data("<html><body>Not JSON</body></html>".utf8))
        #expect(await lookupFailure(validating: "testuser", with: client) == .decoding)
    }

    @Test("a 404 maps to .userNotFound")
    func missingUserIsReported() async {
        let client = lookupClient(status: 404)
        #expect(await lookupFailure(validating: "ghostuser", with: client) == .userNotFound)
    }

    @Test("a 429 with no Retry-After maps to .rateLimited(nil)")
    func throttledWithoutHint() async {
        let client = lookupClient(status: 429)
        #expect(await lookupFailure(validating: "someuser", with: client) == .rateLimited(nil))
    }

    @Test("a 429 with Retry-After carries the parsed delay")
    func throttledWithHint() async {
        let client = lookupClient(status: 429, headers: ["Retry-After": "42"])
        #expect(await lookupFailure(validating: "someuser", with: client) == .rateLimited(42))
    }

    @Test("a 500 maps to .httpError with that status")
    func serverFailureKeepsStatus() async {
        let client = lookupClient(status: 500)
        #expect(await lookupFailure(validating: "someuser", with: client) == .httpError(500))
    }

    @Test("a transport error is wrapped as .network")
    func transportErrorBecomesNetwork() async {
        let client = lookupClient { _ in throw URLError(.notConnectedToInternet) }
        #expect(await lookupFailure(validating: "someuser", with: client) == .network)
    }

    @Test("malformed username is refused before any request")
    func malformedUsernameNeverHitsNetwork() async {
        let client = ListenBrainzClient(transport: UnreachableLBTransport())
        #expect(await lookupFailure(validating: "invalid user@#!", with: client) == .invalidUsername)
    }

    @Test("empty username is refused before any request")
    func emptyUsernameNeverHitsNetwork() async {
        let client = ListenBrainzClient(transport: UnreachableLBTransport())
        #expect(await lookupFailure(validating: "", with: client) == .invalidUsername)
    }

    @Test("41-character username is refused before any request")
    func overlongUsernameNeverHitsNetwork() async {
        let client = ListenBrainzClient(transport: UnreachableLBTransport())
        let fortyOneChars = String(repeating: "a", count: 41)
        #expect(await lookupFailure(validating: fortyOneChars, with: client) == .invalidUsername)
    }

    // MARK: - Canary: error text must never include the username

    @Test("canary: no error rendering contains the username")
    func errorRenderingsStayGeneric() {
        let canary = "CANARY_USER_DO_NOT_LEAK_42"
        let everyCase: [ListenBrainzError] = [
            .invalidUsername,
            .userNotFound,
            .network(URLError(.notConnectedToInternet)),
            .rateLimited(retryAfter: 60),
            .rateLimited(retryAfter: nil),
            .httpError(statusCode: 500),
            .unauthorized,
        ]
        for lbError in everyCase {
            let renderings: [(surface: String, text: String)] = [
                ("localizedDescription", lbError.localizedDescription),
                ("errorDescription", lbError.errorDescription ?? ""),
                ("description", lbError.description),
                ("debugDescription", lbError.debugDescription),
            ]
            for rendering in renderings {
                #expect(!rendering.text.contains(canary), "\(rendering.surface) leaks canary in \(lbError)")
            }
        }
    }
}
