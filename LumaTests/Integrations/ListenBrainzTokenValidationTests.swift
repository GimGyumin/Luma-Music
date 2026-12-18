// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
@testable import Luma

// MARK: - Helpers

/// Delegates every request to the supplied closure.
private struct TokenCheckTransport: ListenBrainzTransport {
    let answer: @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await answer(request)
    }
}

// nonisolated: invoked from the @Sendable transport closure, away from the main actor.
private nonisolated func validateTokenReply(_ status: Int, body: String = "") -> (Data, HTTPURLResponse) {
    let endpoint = URL(string: "https://api.listenbrainz.org/1/validate-token")!
    let head = HTTPURLResponse(url: endpoint, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
    return (Data(body.utf8), head)
}

private let officialAPIRoot = URL(string: "https://api.listenbrainz.org")!

/// Remembers the most recent request. The @Sendable transport closure cannot write to a
/// captured local, so it awaits this main-actor object instead.
@MainActor
private final class LastRequestRecorder {
    private(set) var request: URLRequest?

    func keep(_ incoming: URLRequest) {
        request = incoming
    }
}

/// Client whose every request gets the same canned reply.
private func tokenClient(status: Int, body: String = "") -> ListenBrainzClient {
    ListenBrainzClient(transport: TokenCheckTransport { _ in validateTokenReply(status, body: body) })
}

/// Client that hands each request to `recorder` before replying with `body`.
private func recordingTokenClient(_ recorder: LastRequestRecorder, body: String) -> ListenBrainzClient {
    ListenBrainzClient(transport: TokenCheckTransport { incoming in
        await recorder.keep(incoming)
        return validateTokenReply(200, body: body)
    })
}

/// Validates `token` against the official root and returns the error it threw, or `nil`.
private func tokenValidationError(_ client: ListenBrainzClient, token: String) async -> (any Error)? {
    do {
        _ = try await client.validateToken(token, rootURL: officialAPIRoot)
        Issue.record("validateToken(_:rootURL:) returned instead of throwing")
        return nil
    } catch {
        return error
    }
}

// MARK: - validateToken decoding

@Suite("ListenBrainzClient — validateToken")
struct ListenBrainzTokenValidationTests {

    @Test("200 with valid:true and user_name reports a valid token and its owner")
    func validTokenNamesOwner() async throws {
        let client = tokenClient(status: 200, body: #"{"code":200,"valid":true,"user_name":"alice"}"#)
        let outcome = try await client.validateToken("tok_secret", rootURL: officialAPIRoot)
        #expect(outcome.isValid == true)
        #expect(outcome.username == "alice")
    }

    @Test("200 with valid:false reports an invalid token without throwing")
    func rejectedTokenDoesNotThrow() async throws {
        let client = tokenClient(status: 200, body: #"{"code":200,"valid":false,"user_name":null}"#)
        let outcome = try await client.validateToken("bad_token", rootURL: officialAPIRoot)
        #expect(outcome.isValid == false)
        #expect(outcome.username == nil)
    }

    @Test("200 without user_name leaves the username empty")
    func validTokenWithoutOwner() async throws {
        let client = tokenClient(status: 200, body: #"{"valid":true}"#)
        let outcome = try await client.validateToken("tok_secret", rootURL: officialAPIRoot)
        #expect(outcome.isValid == true)
        #expect(outcome.username == nil)
    }

    @Test("401 reports an invalid token without throwing")
    func unauthorizedIsInvalidNotError() async throws {
        let outcome = try await tokenClient(status: 401).validateToken("bad_token", rootURL: officialAPIRoot)
        #expect(outcome.isValid == false)
        #expect(outcome.username == nil)
    }

    @Test("500 throws httpError(500)")
    func serverFailureThrows() async {
        let thrown = await tokenValidationError(tokenClient(status: 500), token: "tok")
        guard let thrown else { return }
        guard case .httpError(let status) = thrown as? ListenBrainzError else {
            Issue.record("Wanted .httpError, saw \(thrown)")
            return
        }
        #expect(status == 500)
    }

    @Test("a transport failure throws .network")
    func transportFailureThrows() async {
        let client = ListenBrainzClient(transport: TokenCheckTransport { _ in throw URLError(.notConnectedToInternet) })
        let thrown = await tokenValidationError(client, token: "tok")
        guard let thrown else { return }
        guard case .network = thrown as? ListenBrainzError else {
            Issue.record("Wanted .network, saw \(thrown)")
            return
        }
    }

    @Test("a 200 whose body is not JSON throws .decoding")
    func htmlBodyThrowsDecoding() async {
        let thrown = await tokenValidationError(tokenClient(status: 200, body: "<html>not json</html>"), token: "tok")
        guard let thrown else { return }
        guard case .decoding = thrown as? ListenBrainzError else {
            Issue.record("Wanted .decoding, saw \(thrown)")
            return
        }
    }

    @Test("token travels in the Authorization header, never in the URL")
    func tokenOnlyInHeader() async throws {
        let recorder = LastRequestRecorder()
        let client = recordingTokenClient(recorder, body: #"{"valid":true,"user_name":"alice"}"#)

        _ = try await client.validateToken("my_secret_token", rootURL: officialAPIRoot)

        let sent = recorder.request
        #expect(sent?.value(forHTTPHeaderField: "Authorization") == "Token my_secret_token")
        let sentURL = sent?.url?.absoluteString ?? ""
        #expect(!sentURL.contains("my_secret_token"))
    }

    @Test("a custom root keeps its path prefix")
    func customRootKeepsPrefix() async throws {
        let recorder = LastRequestRecorder()
        let client = recordingTokenClient(recorder, body: #"{"valid":true,"user_name":"bob"}"#)
        let selfHostedRoot = URL(string: "https://myhost.example.com/lb")!

        _ = try await client.validateToken("tok", rootURL: selfHostedRoot)

        #expect(recorder.request?.url?.absoluteString == "https://myhost.example.com/lb/1/validate-token")
    }
}

// MARK: - URL normalization

@Suite("ListenBrainzService — normalizeServerURL")
struct ListenBrainzURLNormalizationTests {

    /// Each raw input lines up with the normalized form at the same position.
    @Test("server URLs lose surrounding whitespace and trailing slashes, but keep their path",
          arguments: zip(
              [
                  "https://api.listenbrainz.org/",
                  "https://myserver.com///",
                  "  https://api.listenbrainz.org  ",
                  "  https://api.listenbrainz.org/  ",
                  "https://myhost.com/lb",
                  "https://api.listenbrainz.org",
              ],
              [
                  "https://api.listenbrainz.org",
                  "https://myserver.com",
                  "https://api.listenbrainz.org",
                  "https://api.listenbrainz.org",
                  "https://myhost.com/lb",
                  "https://api.listenbrainz.org",
              ]
          ))
    func normalizes(raw: String, expected: String) {
        #expect(ListenBrainzService.normalizeServerURL(raw) == expected)
    }
}
