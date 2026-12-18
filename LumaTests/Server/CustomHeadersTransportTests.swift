// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftSonic
@testable import Luma

// MARK: - Test doubles

/// Base transport that remembers the last request it was handed and answers
/// every call with an empty 200 response.
private struct RequestCapturingTransport: HTTPTransport {
    actor Inbox {
        private(set) var captured: URLRequest?

        func keep(_ request: URLRequest) {
            captured = request
        }
    }

    let inbox = Inbox()

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        await inbox.keep(request)
        guard let reply = HTTPURLResponse(
            url: URL(string: "https://example.com")!,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        ) else {
            throw URLError(.badServerResponse)
        }
        return (Data(), reply)
    }
}

/// Base transport that behaves as if the device had no connectivity.
private struct OfflineTransport: HTTPTransport {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        throw URLError(.notConnectedToInternet)
    }
}

private let subsonicEndpoint = URL(string: "https://sub.example.com/api")!

// MARK: - Header injection

@Suite("CustomHeadersTransport — header injection")
struct CustomHeadersTransportTests {

    /// Sends `request` through a `CustomHeadersTransport` configured with `extraHeaders`
    /// and returns the request as the base transport received it.
    private func requestSeenByBase(
        _ request: URLRequest,
        extraHeaders: [String: String]
    ) async throws -> URLRequest? {
        let capture = RequestCapturingTransport()
        let wrapper = CustomHeadersTransport(base: capture, headers: extraHeaders)
        _ = try await wrapper.data(for: request)
        return await capture.inbox.captured
    }

    private func endpointRequest(authorization: String? = nil) -> URLRequest {
        var request = URLRequest(url: subsonicEndpoint)
        if let authorization {
            request.setValue(authorization, forHTTPHeaderField: "Authorization")
        }
        return request
    }

    @Test("injects custom headers onto the forwarded request")
    func injectsHeaders() async throws {
        let forwarded = try await requestSeenByBase(
            endpointRequest(),
            extraHeaders: ["CF-Access-Client-Id": "id-123", "X-Custom": "hello"]
        )
        #expect(forwarded?.value(forHTTPHeaderField: "CF-Access-Client-Id") == "id-123")
        #expect(forwarded?.value(forHTTPHeaderField: "X-Custom") == "hello")
    }

    @Test("does not inject headers when map is empty")
    func noHeadersWhenEmpty() async throws {
        let forwarded = try await requestSeenByBase(
            endpointRequest(authorization: "keep-me"),
            extraHeaders: [:]
        )
        #expect(forwarded?.value(forHTTPHeaderField: "Authorization") == "keep-me")
    }

    @Test("preserves existing request headers alongside injected ones")
    func preservesExistingHeaders() async throws {
        let forwarded = try await requestSeenByBase(
            endpointRequest(authorization: "Bearer token"),
            extraHeaders: ["X-Injected": "yes"]
        )
        #expect(forwarded?.value(forHTTPHeaderField: "Authorization") == "Bearer token")
        #expect(forwarded?.value(forHTTPHeaderField: "X-Injected") == "yes")
    }

    @Test("propagates error from base transport")
    func propagatesError() async throws {
        let wrapper = CustomHeadersTransport(base: OfflineTransport(), headers: [:])
        do {
            _ = try await wrapper.data(for: endpointRequest())
            Issue.record("the base transport's failure was swallowed")
        } catch let failure as URLError {
            #expect(failure.code == .notConnectedToInternet)
        } catch {
            Issue.record("unexpected error surfaced: \(error)")
        }
    }
}

// MARK: - Slow-server timeout (disabled — takes ~20s)

@Suite("CustomHeadersTransport — timeout")
struct CustomHeadersTransportTimeoutTests {

    // Turn this on by hand to confirm the dedicated session gives up after its
    // 20 s resource timeout. The target is a black-hole address, so nothing on
    // the path (proxy, firewall) may answer on its behalf.
    @Test(.disabled("Takes ~20s — enable manually to validate timeout config"))
    func defaultInit_timesOutOnHungServer() async throws {
        let wrapper = CustomHeadersTransport(headers: [:])
        // 192.0.2.0/24 is RFC 5737 documentation space: routable, never answers.
        var probe = URLRequest(url: URL(string: "http://192.0.2.1/ping")!)
        // Only a safety net; the session configuration supplies the real limit.
        probe.timeoutInterval = 25

        var failureCode: URLError.Code?
        do {
            _ = try await wrapper.data(for: probe)
        } catch {
            failureCode = (error as? URLError)?.code
        }
        #expect(failureCode == .timedOut || failureCode == .cannotConnectToHost)
    }
}
