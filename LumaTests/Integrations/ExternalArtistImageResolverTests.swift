// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
@testable import Luma

// MARK: - Canned payloads

private let sampleMBID = "5b11f4ce-a62d-471e-81fc-a69a8278c7da"
private let sampleQID = "Q392"

private func jsonData(_ text: String) -> Data {
    Data(text.utf8)
}

/// MusicBrainz artist search result listing the given candidates.
private func searchPayload(_ hits: [(id: String, name: String, score: Int)]) -> Data {
    let entries = hits.map { hit in
        "{\"id\":\"\(hit.id)\",\"name\":\"\(hit.name)\",\"score\":\(hit.score)}"
    }
    return jsonData("{\"artists\":[" + entries.joined(separator: ",") + "]}")
}

/// MusicBrainz artist lookup whose only relation points at a Wikidata entity.
private func artistPayload(linkingTo qid: String) -> Data {
    let resource = "https://www.wikidata.org/wiki/" + qid
    return jsonData("{\"relations\":[{\"type\":\"wikidata\",\"url\":{\"resource\":\"\(resource)\"}}]}")
}

/// MusicBrainz artist lookup with no relations at all.
private let artistPayloadWithoutLinks = jsonData("{\"relations\":[]}")

/// Wikidata entity whose P18 (image) claim names a Commons file.
private func entityPayload(_ qid: String, image file: String) -> Data {
    let claim = "{\"mainsnak\":{\"datavalue\":{\"value\":\"\(file)\"}}}"
    return jsonData("{\"entities\":{\"\(qid)\":{\"claims\":{\"P18\":[\(claim)]}}}}")
}

// MARK: - Scripted HTTP client

/// Plays back scripted answers in order. When the script runs out, the last answer repeats.
@MainActor
private final class ScriptedHTTPClient: ArtistImageHTTPClient {
    typealias Reply = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    private(set) var requestsSeen = 0
    private let script: [Reply]

    init(_ script: [Reply]) {
        self.script = script
    }

    nonisolated func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await answer(request)
    }

    private func answer(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let step = min(requestsSeen, script.count - 1)
        requestsSeen += 1
        return try await script[step](request)
    }
}

/// A 200 OK response carrying `body`.
private func success(_ body: Data) -> ScriptedHTTPClient.Reply {
    { request in
        let status = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        return (body, status)
    }
}

/// A transport failure.
private func failure(_ error: any Error) -> ScriptedHTTPClient.Reply {
    { _ in throw error }
}

// MARK: - Tests

@Suite("ExternalArtistImageResolver")
@MainActor
struct ExternalArtistImageResolverTests {

    // MARK: Lookup by MBID

    @Test("An MBID resolves through Wikidata to a Commons file URL")
    func mbidResolvesToCommonsFile() async {
        let http = ScriptedHTTPClient([
            success(artistPayload(linkingTo: sampleQID)),
            success(entityPayload(sampleQID, image: "Test_Artist.jpg"))
        ])
        let lookup = ExternalArtistImageResolver(httpClient: http)

        let link = await lookup.resolveImageURL(forArtistMBID: sampleMBID)?.absoluteString

        #expect(link?.contains("Special:FilePath/Test_Artist.jpg") == true)
        #expect(link?.contains("width=500") == true)
        #expect(http.requestsSeen == 2)
    }

    @Test("An artist without a Wikidata link yields no image")
    func mbidWithoutWikidataLink() async {
        let http = ScriptedHTTPClient([success(artistPayloadWithoutLinks)])
        let lookup = ExternalArtistImageResolver(httpClient: http)

        let resolved = await lookup.resolveImageURL(forArtistMBID: sampleMBID)
        #expect(resolved == nil)
    }

    @Test("A Wikidata entity without an image claim yields no image")
    func entityWithoutImageClaim() async {
        let entityWithoutImage = jsonData("{\"entities\":{\"\(sampleQID)\":{\"claims\":{}}}}")
        let http = ScriptedHTTPClient([
            success(artistPayload(linkingTo: sampleQID)),
            success(entityWithoutImage)
        ])
        let lookup = ExternalArtistImageResolver(httpClient: http)

        let resolved = await lookup.resolveImageURL(forArtistMBID: sampleMBID)
        #expect(resolved == nil)
    }

    @Test("Resolving the same MBID twice is answered from the cache")
    func repeatedMBIDIsServedFromCache() async {
        let http = ScriptedHTTPClient([
            success(artistPayload(linkingTo: sampleQID)),
            success(entityPayload(sampleQID, image: "Artist.jpg"))
        ])
        let lookup = ExternalArtistImageResolver(httpClient: http)

        let first = await lookup.resolveImageURL(forArtistMBID: sampleMBID)
        let second = await lookup.resolveImageURL(forArtistMBID: sampleMBID)

        #expect(first == second)
        #expect(http.requestsSeen == 2)
    }

    @Test("Simultaneous lookups of one MBID are merged into a single request")
    func simultaneousMBIDLookupsAreMerged() async {
        let http = ScriptedHTTPClient([success(artistPayloadWithoutLinks)])
        let lookup = ExternalArtistImageResolver(httpClient: http)

        async let lookupA = lookup.resolveImageURL(forArtistMBID: sampleMBID)
        async let lookupB = lookup.resolveImageURL(forArtistMBID: sampleMBID)
        async let lookupC = lookup.resolveImageURL(forArtistMBID: sampleMBID)

        let answers = await [lookupA, lookupB, lookupC]
        #expect(answers[0] == answers[1] && answers[1] == answers[2])
        #expect(http.requestsSeen == 1)
    }

    @Test("A transport failure yields no image instead of an error")
    func transportFailureYieldsNil() async {
        struct Offline: Error {}
        let http = ScriptedHTTPClient([failure(Offline())])
        let lookup = ExternalArtistImageResolver(httpClient: http)

        let resolved = await lookup.resolveImageURL(forArtistMBID: sampleMBID)
        #expect(resolved == nil)
    }

    @Test("Back-to-back MusicBrainz lookups wait at least one second apart")
    func musicBrainzCallsAreSpacedBySecond() async {
        let http = ScriptedHTTPClient([success(artistPayloadWithoutLinks), success(artistPayloadWithoutLinks)])
        let lookup = ExternalArtistImageResolver(httpClient: http)

        let started = Date()
        _ = await lookup.resolveImageURL(forArtistMBID: sampleMBID)
        _ = await lookup.resolveImageURL(forArtistMBID: "another-mbid")
        let elapsed = Date().timeIntervalSince(started)

        #expect(elapsed >= 1.0)
    }

    // MARK: Lookup by name

    @Test("An artist name resolves through search to a Commons file URL")
    func nameResolvesToCommonsFile() async {
        let http = ScriptedHTTPClient([
            success(searchPayload([(id: sampleMBID, name: "Test Artist", score: 100)])),
            success(artistPayload(linkingTo: sampleQID)),
            success(entityPayload(sampleQID, image: "Test_Artist.jpg"))
        ])
        let lookup = ExternalArtistImageResolver(httpClient: http)

        let link = await lookup.resolveImageURL(forArtistName: "Test Artist")?.absoluteString

        #expect(link?.contains("Special:FilePath") == true)
        #expect(http.requestsSeen == 3)
    }

    @Test("A weak search match stops before any further lookup")
    func weakSearchMatchStopsEarly() async {
        let http = ScriptedHTTPClient([
            success(searchPayload([(id: sampleMBID, name: "Someone Else", score: 50)]))
        ])
        let lookup = ExternalArtistImageResolver(httpClient: http)

        let resolved = await lookup.resolveImageURL(forArtistName: "Unknown Artist XYZ123")

        #expect(resolved == nil)
        #expect(http.requestsSeen == 1)
    }

    @Test("An exact name match scoring in the 80s goes on to the artist lookup")
    func exactNameWithModestScoreContinues() async {
        let http = ScriptedHTTPClient([
            success(searchPayload([(id: sampleMBID, name: "Test Artist", score: 83)])),
            success(artistPayloadWithoutLinks)
        ])
        let lookup = ExternalArtistImageResolver(httpClient: http)

        _ = await lookup.resolveImageURL(forArtistName: "Test Artist")

        // An exact name at score 83 is trusted, so the artist lookup follows the search.
        #expect(http.requestsSeen == 2)
    }

    @Test("Resolving the same name twice is answered from the cache")
    func repeatedNameIsServedFromCache() async {
        let http = ScriptedHTTPClient([
            success(searchPayload([(id: sampleMBID, name: "Test Artist", score: 100)])),
            success(artistPayload(linkingTo: sampleQID)),
            success(entityPayload(sampleQID, image: "Test_Artist.jpg"))
        ])
        let lookup = ExternalArtistImageResolver(httpClient: http)

        let first = await lookup.resolveImageURL(forArtistName: "Test Artist")
        let second = await lookup.resolveImageURL(forArtistName: "Test Artist")

        #expect(first != nil)
        #expect(first == second)
        #expect(http.requestsSeen == 3)
    }

    @Test("Simultaneous lookups of one name are merged into a single request")
    func simultaneousNameLookupsAreMerged() async {
        // A weak match ends the work right after the search: a single call, no rate-limit wait.
        let http = ScriptedHTTPClient([
            success(searchPayload([(id: sampleMBID, name: "Other", score: 30)]))
        ])
        let lookup = ExternalArtistImageResolver(httpClient: http)

        let answers = await withTaskGroup(of: URL?.self) { group in
            for _ in 0..<5 {
                group.addTask { await lookup.resolveImageURL(forArtistName: "Test Artist") }
            }
            var collected: [URL?] = []
            for await answer in group { collected.append(answer) }
            return collected
        }

        #expect(answers.count == 5)
        #expect(answers.allSatisfy { $0 == nil })
        #expect(http.requestsSeen == 1)
    }

    // MARK: Blank MBID

    @Test("An empty MBID is rejected without touching the network")
    func emptyMBIDIsRejectedLocally() async {
        let http = ScriptedHTTPClient([])
        let lookup = ExternalArtistImageResolver(httpClient: http)

        let resolved = await lookup.resolveImageURL(forArtistMBID: "")

        #expect(resolved == nil)
        #expect(http.requestsSeen == 0)
    }

    @Test("A blank MBID is rejected without touching the network")
    func blankMBIDIsRejectedLocally() async {
        let http = ScriptedHTTPClient([])
        let lookup = ExternalArtistImageResolver(httpClient: http)

        let resolved = await lookup.resolveImageURL(forArtistMBID: "   ")

        #expect(resolved == nil)
        #expect(http.requestsSeen == 0)
    }
}
