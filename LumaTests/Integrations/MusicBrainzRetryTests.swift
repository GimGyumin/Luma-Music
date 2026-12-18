// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Synchronization
import Testing
@testable import Luma

@Suite("MusicBrainz retry", .serialized)
struct MusicBrainzRetryTests {
    @Test func musicBrainzRetriesHttpFailuresThenCachesTheResult() async throws {
        ScriptedMusicBrainzProtocol.record.withLock { $0 = .init(statuses: [429, 503, 200]) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ScriptedMusicBrainzProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let service = MusicBrainzCatalogService(session: session, requestInterval: 0.01, retryBaseDelay: 0.01)
        #expect(await service.catalogISRC(title: "Song", artist: "Artist", album: "Album") == "USUM71703861")
        #expect(await service.catalogISRC(title: "Song", artist: "Artist", album: "Album") == "USUM71703861")
        let times = ScriptedMusicBrainzProtocol.record.withLock { $0.times }
        #expect(times.count == 3)
        if times.count == 3 { #expect(times[1].timeIntervalSince(times[0]) >= 0.05) }
    }

    @Test func musicBrainzDoesNotRetryAuthorizationOrFallbackQueriesAfterFailure() async throws {
        ScriptedMusicBrainzProtocol.record.withLock { $0 = .init(statuses: [403]) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ScriptedMusicBrainzProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let service = MusicBrainzCatalogService(session: session, requestInterval: 0.01, retryBaseDelay: 0.01)
        #expect(await service.catalogISRC(title: "Song", artist: "Artist", album: "Album") == nil)
        #expect(await service.catalogISRC(title: "Song", artist: "Artist", album: "Album") == nil)
        #expect(ScriptedMusicBrainzProtocol.record.withLock { $0.times.count } == 1)
    }
}

nonisolated private final class ScriptedMusicBrainzProtocol: URLProtocol, @unchecked Sendable {
    struct Record { var statuses: [Int]; var times: [Date] = [] }
    static let record = Mutex(Record(statuses: []))
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let status = Self.record.withLock { value in
            value.times.append(Date())
            return value.statuses.isEmpty ? 200 : value.statuses.removeFirst()
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
            headerFields: ["Content-Type": "application/json", "Retry-After": "0.05"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"recordings":[{"title":"Song","isrcs":["USUM71703861"]}]}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
