// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
@testable import Luma

// MARK: - Fixtures

/// Two releases: the first fills every optional field plus a few the client does not model,
/// the second carries only the required ones.
private let pairOfReleasesBody = Data("""
{"payload": {"releases": [
  {"release_group_mbid": "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee", "release_name": "Fixture Album One",
   "artist_credit_name": "Fixture Artist One", "release_date": "2026-03-15",
   "caa_id": 987654321, "caa_release_mbid": "ffffffff-0000-1111-2222-333333333333",
   "release_mbid": "11111111-2222-3333-4444-555555555555",
   "artist_mbids": ["66666666-7777-8888-9999-aaaaaaaaaaaa"], "confidence": 0.95},
  {"release_group_mbid": "bbbbbbbb-cccc-dddd-eeee-ffffffffffff", "release_name": "Fixture Album Two",
   "artist_credit_name": "Fixture Artist Two", "release_date": "2026-04-01"}
]}}
""".utf8)

private let unparseableBody = Data("{ not valid json }".utf8)

private let noReleasesBody = Data(#"{ "payload": { "releases": [] } }"#.utf8)

// MARK: - Mock transport

/// Hands out pre-loaded replies first-in, first-out. Once drained it fails like a timed-out request.
@MainActor
private final class ReplayingReleasesTransport: ListenBrainzTransport {
    private var backlog: [(Data, HTTPURLResponse)] = []

    func load(status: Int, body: Data = Data(), headers: [String: String]? = nil) {
        let origin = URL(string: "https://api.listenbrainz.org")!
        let reply = HTTPURLResponse(url: origin, statusCode: status, httpVersion: nil, headerFields: headers)!
        backlog.append((body, reply))
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if backlog.isEmpty {
            throw URLError(.timedOut)
        }
        return backlog.removeFirst()
    }
}

/// Client wired to a transport holding exactly one reply.
private func releasesClient(status: Int, body: Data = Data(), headers: [String: String]? = nil) -> ListenBrainzClient {
    let transport = ReplayingReleasesTransport()
    transport.load(status: status, body: body, headers: headers)
    return ListenBrainzClient(transport: transport)
}

/// Fetches fresh releases and returns whatever was thrown, or `nil` on success.
private func errorFromFetch(_ client: ListenBrainzClient, user: String = "testuser") async -> (any Error)? {
    do {
        _ = try await client.freshReleases(forUser: user)
    } catch {
        return error
    }
    return nil
}

// MARK: - Happy path

@Suite("ListenBrainzClient — freshReleases")
struct ListenBrainzClientFreshReleasesTests {

    @Test("two releases decode with every field mapped")
    func decodesBothReleases() async throws {
        let releases = try await releasesClient(status: 200, body: pairOfReleasesBody).freshReleases(forUser: "testuser")

        try #require(releases.count == 2)
        let full = releases[0]
        let sparse = releases[1]
        #expect(full.artistCreditName == "Fixture Artist One")
        #expect(full.releaseName == "Fixture Album One")
        #expect(full.releaseDate == "2026-03-15")
        #expect(full.releaseGroupMbid == "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee")
        #expect(full.caaId == 987654321)
        #expect(full.caaReleaseMbid == "ffffffff-0000-1111-2222-333333333333")
        #expect(sparse.artistCreditName == "Fixture Artist Two")
        #expect(sparse.caaId == nil)
        #expect(sparse.caaReleaseMbid == nil)
    }

    @Test("an empty releases list decodes to no releases")
    func decodesEmptyList() async throws {
        let releases = try await releasesClient(status: 200, body: noReleasesBody).freshReleases(forUser: "testuser")
        #expect(releases.isEmpty)
    }

    @Test("fields the model does not declare are ignored")
    func toleratesExtraFields() async throws {
        let releases = try await releasesClient(status: 200, body: pairOfReleasesBody).freshReleases(forUser: "testuser")
        #expect(releases.count == 2)
    }

    // MARK: - HTTP error mapping

    @Test("a 404 surfaces as userNotFound")
    func missingUserMapsToUserNotFound() async {
        let thrown = await errorFromFetch(releasesClient(status: 404), user: "ghost")
        #expect(thrown is ListenBrainzError)
        guard case .userNotFound? = thrown as? ListenBrainzError else {
            Issue.record("Wanted .userNotFound, saw \(String(describing: thrown))")
            return
        }
    }

    @Test("a 429 with Retry-After surfaces the parsed delay")
    func throttlingKeepsRetryHint() async {
        let thrown = await errorFromFetch(releasesClient(status: 429, headers: ["Retry-After": "30"]))
        guard case .rateLimited(let wait)? = thrown as? ListenBrainzError else {
            Issue.record("Wanted .rateLimited, saw \(String(describing: thrown))")
            return
        }
        #expect(wait == 30)
    }

    @Test("a 429 without Retry-After surfaces rateLimited(retryAfter: nil)")
    func throttlingWithoutHint() async {
        let thrown = await errorFromFetch(releasesClient(status: 429))
        guard case .rateLimited(let wait)? = thrown as? ListenBrainzError else {
            Issue.record("Wanted .rateLimited(nil), saw \(String(describing: thrown))")
            return
        }
        #expect(wait == nil)
    }

    @Test("a 500 surfaces as httpError carrying the status")
    func serverFailureKeepsStatus() async {
        let thrown = await errorFromFetch(releasesClient(status: 500))
        guard case .httpError(let status)? = thrown as? ListenBrainzError else {
            Issue.record("Wanted .httpError(500), saw \(String(describing: thrown))")
            return
        }
        #expect(status == 500)
    }

    @Test("an unparseable body surfaces as decoding")
    func garbageBodyMapsToDecoding() async {
        let thrown = await errorFromFetch(releasesClient(status: 200, body: unparseableBody))
        guard case .decoding? = thrown as? ListenBrainzError else {
            Issue.record("Wanted .decoding, saw \(String(describing: thrown))")
            return
        }
    }

    @Test("a transport failure surfaces as network")
    func timeoutMapsToNetwork() async {
        // Nothing loaded, so the transport throws URLError(.timedOut).
        let thrown = await errorFromFetch(ListenBrainzClient(transport: ReplayingReleasesTransport()))
        guard case .network? = thrown as? ListenBrainzError else {
            Issue.record("Wanted .network, saw \(String(describing: thrown))")
            return
        }
    }

    // MARK: - Canary

    @Test("canary: error text never repeats the username")
    func errorTextOmitsUsername() async {
        let canary = "CANARY_USER_DO_NOT_LEAK_42"
        let thrown = await errorFromFetch(releasesClient(status: 404), user: canary)
        guard let thrown else { return }
        guard let lbError = thrown as? ListenBrainzError else {
            Issue.record("Wanted a ListenBrainzError, saw \(thrown)")
            return
        }
        let plain = lbError.description
        let localized = lbError.errorDescription ?? ""
        #expect(!plain.contains(canary), "description exposed canary: \"\(plain)\"")
        #expect(!localized.contains(canary), "errorDescription exposed canary: \"\(localized)\"")
    }
}
