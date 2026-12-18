// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
@testable import Luma

// MARK: - Fixtures

private let twoNeighboursBody = Data("""
{"similarArtists": {"artists": [
  {"score": 3389, "name": "Brian May", "artist_mbid": "mb-brian"},
  {"score": 2100, "name": "Iggy Pop", "artist_mbid": "mb-iggy"}
]}}
""".utf8)

/// First entry lacks its MBID and must be dropped; the second is well-formed.
private let oneBrokenNeighbourBody = Data("""
{"similarArtists": {"artists": [
  {"score": 999, "name": "Missing MBID"},
  {"score": 50, "name": "Valid Artist", "artist_mbid": "mb-valid"}
]}}
""".utf8)

// MARK: - Transport

/// Keeps every request it receives and answers from a FIFO list of replies;
/// with nothing left to answer it throws a timeout.
@MainActor
private final class RequestLoggingTransport: ListenBrainzTransport {
    private(set) var received: [URLRequest] = []
    private var replies: [(Data, HTTPURLResponse)] = []

    var callCount: Int { received.count }
    var lastRequest: URLRequest? { received.last }

    func queueReply(status: Int, body: Data = Data()) {
        let host = URL(string: "https://listenbrainz.org")!
        let reply = HTTPURLResponse(url: host, statusCode: status, httpVersion: nil, headerFields: nil)!
        replies.append((body, reply))
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        received.append(request)
        if replies.isEmpty {
            throw URLError(.timedOut)
        }
        return replies.removeFirst()
    }
}

/// Builds a transport with one queued reply and a client using it.
private func similarSetup(status: Int, body: Data = Data()) -> (ListenBrainzClient, RequestLoggingTransport) {
    let transport = RequestLoggingTransport()
    transport.queueReply(status: status, body: body)
    return (ListenBrainzClient(transport: transport), transport)
}

/// Returns the error `similarArtists(mbid:)` threw, or `nil` when it returned.
private func similarLookupError(_ client: ListenBrainzClient, mbid: String) async -> (any Error)? {
    do {
        _ = try await client.similarArtists(mbid: mbid)
    } catch {
        return error
    }
    return nil
}

// MARK: - Tests

@Suite("ListenBrainzClient — similarArtists")
struct ListenBrainzClientSimilarArtistsTests {

    @Test("a 200 with valid JSON yields the decoded artists")
    func decodesNeighbours() async throws {
        let (client, transport) = similarSetup(status: 200, body: twoNeighboursBody)

        let artists = try await client.similarArtists(mbid: "bowie-mbid")

        try #require(artists.count == 2)
        let top = artists[0]
        #expect(top.name == "Brian May")
        #expect(top.artistMbid == "mb-brian")
        #expect(top.score == 3389)
        #expect(artists[1].name == "Iggy Pop")
        #expect(transport.callCount == 1)
    }

    @Test("a 404 yields no artists and no error")
    func unknownArtistIsEmpty() async throws {
        let (client, _) = similarSetup(status: 404)
        let artists = try await client.similarArtists(mbid: "unknown-mbid")
        #expect(artists.isEmpty)
    }

    @Test("a 429 throws rateLimited")
    func throttlingThrows() async {
        let (client, _) = similarSetup(status: 429)
        let thrown = await similarLookupError(client, mbid: "some-mbid")
        guard case .rateLimited? = thrown as? ListenBrainzError else {
            Issue.record("Wanted .rateLimited, saw \(String(describing: thrown))")
            return
        }
    }

    @Test("a 500 throws httpError(500)")
    func serverFailureThrows() async {
        let (client, _) = similarSetup(status: 500)
        let thrown = await similarLookupError(client, mbid: "some-mbid")
        guard case .httpError(500)? = thrown as? ListenBrainzError else {
            Issue.record("Wanted .httpError(500), saw \(String(describing: thrown))")
            return
        }
    }

    @Test("a broken entry is dropped while its valid sibling survives")
    func brokenEntryIsSkipped() async throws {
        let (client, _) = similarSetup(status: 200, body: oneBrokenNeighbourBody)

        let artists = try await client.similarArtists(mbid: "some-mbid")

        try #require(artists.count == 1)
        let survivor = artists[0]
        #expect(survivor.name == "Valid Artist")
        #expect(survivor.artistMbid == "mb-valid")
    }

    @Test("the request targets listenbrainz.org and embeds the MBID")
    func requestEmbedsMBID() async throws {
        let mbid = "5441c29d-3602-4898-b1a1-b77fa23b8e50"
        let (client, transport) = similarSetup(status: 200, body: twoNeighboursBody)

        _ = try await client.similarArtists(mbid: mbid)

        let sentURL = transport.lastRequest?.url?.absoluteString ?? ""
        #expect(sentURL.contains("listenbrainz.org"))
        #expect(sentURL.contains(mbid))
    }
}
