// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftData
import SwiftSonic
import Testing
@testable import Luma

// MARK: - Shared transport double

/// Transport that answers every request the same way: with a fixed body and status, or by
/// throwing a `URLError`. Shared by several suites.
nonisolated struct StubHTTPTransport: HTTPTransport, Sendable {
    nonisolated enum Outcome: Sendable {
        case response(data: Data, statusCode: Int)
        case urlError(URLError.Code)
    }

    let outcome: Outcome

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        switch outcome {
        case .urlError(let code):
            throw URLError(code)
        case .response(let body, let statusCode):
            let url = request.url ?? Self.fallbackURL
            guard let response = HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: "HTTP/1.1", headerFields: nil) else {
                throw URLError(.badServerResponse)
            }
            return (body, response)
        }
    }

    private static let fallbackURL = URL(string: "https://stub.example.com")!
}

// MARK: - Mapping

@Suite("Connection test error mapping")
@MainActor
struct ConnectionTestErrorMappingTests {

    private func makeService() throws -> ServerService {
        ServerService(
            state: ServerState(), keychain: MockKeychain(),
            modelContainer: try ModelContainer.luma(inMemory: true), cacheService: MockCacheService()
        )
    }

    /// Pings through a real client whose transport always produces `outcome` and returns
    /// what the client threw, or `nil` if the ping succeeded.
    private func pingFailure(for outcome: StubHTTPTransport.Outcome) async -> (any Error)? {
        let configuration = ServerConfiguration(
            serverURL: URL(string: "https://music.example.com")!,
            username: "listener", password: "secret"
        )
        let client = SwiftSonicClient(
            configuration: configuration, transport: StubHTTPTransport(outcome: outcome), retryPolicy: .none
        )
        do {
            try await client.ping()
            return nil
        } catch {
            return error
        }
    }

    /// The `ConnectionTestError` the service derives from a ping that met `outcome`.
    private func mappedFailure(for outcome: StubHTTPTransport.Outcome) async throws -> ConnectionTestError {
        let failure = await pingFailure(for: outcome)
        let thrown = try #require(failure)
        return try await mapped(thrown)
    }

    private func mapped(_ failure: any Error) async throws -> ConnectionTestError {
        let service = try makeService()
        return await service.mapToConnectionTestError(failure)
    }

    private func body(_ text: String) -> Data {
        Data(text.utf8)
    }

    private func failedEnvelope(code: Int, message: String) -> Data {
        body(#"{"subsonic-response":{"status":"failed","version":"1.16.1","error":{"code":\#(code),"message":"\#(message)"}}}"#)
    }

    // MARK: Transport failures

    @Test("each URLError family maps to its own case", arguments: [
        (.cannotFindHost, .dnsFailure),
        (.dnsLookupFailed, .dnsFailure),
        (.cannotConnectToHost, .cannotConnect),
        (.notConnectedToInternet, .cannotConnect),
        (.networkConnectionLost, .cannotConnect),
        (.timedOut, .timeout),
        (.serverCertificateUntrusted, .certificate),
        (.serverCertificateHasBadDate, .certificate),
        (.serverCertificateHasUnknownRoot, .certificate),
        (.serverCertificateNotYetValid, .certificate),
        (.clientCertificateRejected, .certificate),
        (.clientCertificateRequired, .certificate),
        (.appTransportSecurityRequiresSecureConnection, .atsBlocked),
    ] as [(URLError.Code, ConnectionTestError)])
    func urlErrorFamily(_ code: URLError.Code, _ expected: ConnectionTestError) async throws {
        let result = try await mappedFailure(for: .urlError(code))
        #expect(result == expected)
    }

    @Test("an address without a scheme or host is an invalid URL, before any request", arguments: [
        "music.example.com",
        "not a url",
        "",
    ])
    func addressWithoutSchemeOrHost(_ address: String) async throws {
        let service = try makeService()
        await #expect(throws: ConnectionTestError.invalidURL) {
            try await service.testConnection(url: address, username: "listener", password: "secret", customHeaders: [:])
        }
    }

    // MARK: HTTP status

    @Test("HTTP 401 and 403 mean the credentials were rejected", arguments: [401, 403])
    func rejectedCredentialsStatus(_ status: Int) async throws {
        let result = try await mappedFailure(for: .response(data: Data(), statusCode: status))
        #expect(result == .unauthorized)
    }

    @Test("another error status keeps its number", arguments: [404, 500, 502])
    func otherErrorStatus(_ status: Int) async throws {
        let result = try await mappedFailure(for: .response(data: Data(), statusCode: status))
        #expect(result == .httpError(statusCode: status))
    }

    @Test("a 429 rate-limit response is reported as HTTP 429")
    func rateLimited() async throws {
        let result = try await mappedFailure(for: .response(data: Data(), statusCode: 429))
        #expect(result == .httpError(statusCode: 429))
    }

    // MARK: Response body

    @Test("a 200 response that isn't a Subsonic envelope is not a Subsonic server")
    func nonSubsonicBody() async throws {
        let page = body("<!doctype html><html><body>Welcome to nginx!</body></html>")
        let result = try await mappedFailure(for: .response(data: page, statusCode: 200))
        #expect(result == .notSubsonicServer)
    }

    @Test("a Subsonic authentication error code means the credentials were rejected",
          arguments: [40, 41, 42, 43, 44, 50])
    func subsonicAuthenticationCode(_ code: Int) async throws {
        let envelope = failedEnvelope(code: code, message: "Not allowed")
        let result = try await mappedFailure(for: .response(data: envelope, statusCode: 200))
        #expect(result == .unauthorized)
    }

    @Test("another Subsonic error code keeps the code and the server's message")
    func otherSubsonicCode() async throws {
        let envelope = failedEnvelope(code: 70, message: "Not found")
        let result = try await mappedFailure(for: .response(data: envelope, statusCode: 200))
        #expect(result == .subsonicError(code: .notFound, message: "Not found"))
        #expect(result.presentation.technicalCode == "subsonic-70: Not found")
    }

    @Test("an unrecognised Subsonic error code is kept as unknown")
    func unrecognisedSubsonicCode() async throws {
        let envelope = failedEnvelope(code: 999, message: "Odd failure")
        let result = try await mappedFailure(for: .response(data: envelope, statusCode: 200))
        #expect(result == .subsonicError(code: .unknown, message: "Odd failure"))
    }

    // MARK: Client-side refusals

    @Test("an invalid client configuration keeps its own case")
    func invalidConfiguration() async throws {
        let result = try await mapped(SwiftSonicError.invalidConfiguration("Could not build URL"))
        #expect(result == .invalidConfiguration)
    }

    @Test("a refused cross-domain redirect keeps its own case")
    func insecureRedirect() async throws {
        let origin = try #require(URL(string: "https://music.example.com/rest/ping.view"))
        let destination = try #require(URL(string: "https://elsewhere.example.net/rest/ping.view"))
        let result = try await mapped(SwiftSonicError.insecureRedirect(from: origin, to: destination))
        #expect(result == .insecureRedirect)
    }

    // MARK: Foreign errors

    @Test("a foreign error keeps its domain and code")
    func foreignError() async throws {
        let result = try await mapped(NSError(domain: "com.example.storage", code: 42))
        #expect(result == .unknown(domain: "com.example.storage", code: 42))
    }

    @Test("a URLError that didn't come through the client is unknown, not a network case")
    func unwrappedURLError() async throws {
        let result = try await mapped(URLError(.cancelled))
        #expect(result == .unknown(domain: NSURLErrorDomain, code: URLError.Code.cancelled.rawValue))
        #expect(result.presentation.technicalCode == "NSURLErrorDomain -999")
    }
}

// MARK: - Presentation

@Suite("Connection test error presentation")
struct ConnectionTestErrorPresentationTests {

    @Test("each case carries its diagnostic code", arguments: [
        (.invalidURL, "invalid-url"),
        (.dnsFailure, "dns-failure"),
        (.cannotConnect, "cannot-connect"),
        (.timeout, "timeout"),
        (.certificate, "certificate-error"),
        (.atsBlocked, "ats-blocked"),
        (.unauthorized, "unauthorized"),
        (.httpError(statusCode: 502), "http-502"),
        (.subsonicError(code: .notFound, message: "Not found"), "subsonic-70: Not found"),
        (.subsonicError(code: .notFound, message: nil), "subsonic-70"),
        (.subsonicError(code: .generic, message: "Boom"), "subsonic-0: Boom"),
        (.notSubsonicServer, "not-subsonic"),
        (.invalidConfiguration, "invalid-config"),
        (.insecureRedirect, "insecure-redirect"),
        (.unknown(domain: "NSURLErrorDomain", code: -999), "NSURLErrorDomain -999"),
    ] as [(ConnectionTestError, String)])
    func diagnosticCode(_ error: ConnectionTestError, _ expected: String) {
        #expect(error.presentation.technicalCode == expected)
    }

    @Test("errorDescription is the presentation's explanation", arguments: [
        .invalidURL, .dnsFailure, .cannotConnect, .timeout, .certificate, .atsBlocked, .unauthorized,
        .httpError(statusCode: 500), .subsonicError(code: .notFound, message: "Not found"),
        .notSubsonicServer, .invalidConfiguration, .insecureRedirect,
        .unknown(domain: "com.example.storage", code: 42),
    ] as [ConnectionTestError])
    func errorDescriptionMatchesPresentation(_ error: ConnectionTestError) {
        #expect(error.errorDescription == error.presentation.description)
    }

    @Test("every case has a non-empty headline and explanation", arguments: [
        .invalidURL, .dnsFailure, .cannotConnect, .timeout, .certificate, .atsBlocked, .unauthorized,
        .httpError(statusCode: 500), .subsonicError(code: .notFound, message: nil),
        .notSubsonicServer, .invalidConfiguration, .insecureRedirect,
        .unknown(domain: "com.example.storage", code: 42),
    ] as [ConnectionTestError])
    func presentationIsFilledIn(_ error: ConnectionTestError) {
        let presentation = error.presentation
        #expect(!presentation.title.isEmpty)
        #expect(!presentation.description.isEmpty)
    }
}
