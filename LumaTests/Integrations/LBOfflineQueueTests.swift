// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
@testable import Luma

// MARK: - Test helpers

private let tokenAcceptedBody = Data(#"{"valid":true,"user_name":"alice"}"#.utf8)
private let scrobbleRoot = URL(string: "https://api.listenbrainz.org")!

/// Replies from a fixed script, one entry per request in order. Once the script runs dry,
/// every further request gets `fallback` with an empty body. All requests are recorded.
@MainActor
private final class QueueScriptTransport: ListenBrainzTransport {
    private var upcoming: [(status: Int, body: Data)]
    private let fallback: Int
    private(set) var requests = [URLRequest]()

    init(_ script: [(status: Int, body: Data)] = [], fallback: Int = 200) {
        upcoming = script
        self.fallback = fallback
    }

    /// Accepts the scrobbling token on the first request, then answers with `statuses`
    /// (empty bodies), then with `fallback`.
    static func acceptingToken(then statuses: [Int] = [], fallback: Int = 200) -> QueueScriptTransport {
        let script: [(status: Int, body: Data)] = [(status: 200, body: tokenAcceptedBody)] + statuses.map { (status: $0, body: Data()) }
        return QueueScriptTransport(script, fallback: fallback)
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests += [request]
        let entry = upcoming.isEmpty ? (status: fallback, body: Data()) : upcoming.removeFirst()
        let reply = HTTPURLResponse(url: request.url!, statusCode: entry.status, httpVersion: nil, headerFields: nil)!
        return (entry.body, reply)
    }
}

/// A unique, not-yet-existing JSON path in the temporary directory.
private func scratchQueueFile() -> URL {
    URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("\(UUID().uuidString).json")
}

private func scratchDefaults() -> UserDefaults {
    UserDefaults(suiteName: "test.queue.\(UUID().uuidString)")!
}

private func kidATrack(duration seconds: TimeInterval = 300) -> DisplayableSong {
    DisplayableSong(
        id: "s1",
        title: "Motion Picture Soundtrack",
        artist: "Radiohead",
        albumId: "alb1",
        albumName: "Kid A",
        artistId: "art1",
        duration: seconds,
        trackNumber: 10
    )
}

/// A service over `transport` with the token "tok" already validated and saved.
/// Saving the token uses up the transport's first reply.
private func scrobblingService(over transport: any ListenBrainzTransport, queueFile: URL) async throws -> ListenBrainzService {
    let configured = ListenBrainzService(
        client: ListenBrainzClient(transport: transport),
        keychain: SubmitMockKeychain(),
        userDefaults: scratchDefaults(),
        queueFileURL: queueFile
    )
    try await configured.validateAndSaveScrobblingToken("tok", rootURL: scrobbleRoot)
    return configured
}

/// Decodes the JSON body of `request` as a dictionary.
private func decodedBody(of request: URLRequest?) throws -> [String: Any]? {
    try JSONSerialization.jsonObject(with: request?.httpBody ?? Data()) as? [String: Any]
}

// MARK: - PendingListen — Codable round-trip

@Suite("PendingListen — Codable round-trip")
struct PendingListenCodableTests {

    private func roundTripped(_ listen: PendingListen) throws -> PendingListen {
        try JSONDecoder().decode(PendingListen.self, from: JSONEncoder().encode(listen))
    }

    /// One listen with every field filled in, and one with both optional fields left `nil`.
    @Test("a pending listen reads back from JSON exactly as it was written", arguments: [
        PendingListen(listenedAt: 1_700_000_000, trackName: "Motion Picture Soundtrack", artistName: "Radiohead", releaseName: "Kid A", durationMs: 154_000),
        PendingListen(listenedAt: 1_000, trackName: "T", artistName: "A", releaseName: nil, durationMs: nil),
    ])
    func listenSurvivesRoundTrip(_ original: PendingListen) throws {
        let restored = try roundTripped(original)
        #expect(restored == original)
    }
}

// MARK: - Queue file persistence

@Suite("Queue file persistence")
struct QueueFileTests {

    @Test("a listen queued by one service instance is loaded by the next one on the same file")
    func queueReloadedByNewInstance() async throws {
        let queueFile = scratchQueueFile()
        defer { try? FileManager.default.removeItem(at: queueFile) }

        // First instance: token saved, then a listen fails with 503 and lands in the queue.
        let writer = try await scrobblingService(
            over: QueueScriptTransport.acceptingToken(fallback: 503),
            queueFile: queueFile
        )
        await writer.notifyScrobbleThreshold(song: kidATrack(), startDate: Date())
        let queuedByWriter = await writer.pendingListenCount
        #expect(queuedByWriter == 1)

        // Second instance on the same file. Its credentials are seeded by hand so that
        // loadPersistedState sees a scrobbling token; the 503 fallback keeps the automatic
        // flush from emptying the queue it just loaded.
        let seededKeychain = SubmitMockKeychain()
        for (key, value) in [("app.luma.listenbrainz.token", "tok"), ("app.luma.listenbrainz.username", "alice")] {
            try await seededKeychain.store(value, forKey: key)
        }
        let seededDefaults = scratchDefaults()
        seededDefaults.set(true, forKey: "app.luma.listenbrainz.scrobbling.isEnabled")
        let reader = ListenBrainzService(
            client: ListenBrainzClient(transport: QueueScriptTransport(fallback: 503)),
            keychain: seededKeychain,
            userDefaults: seededDefaults,
            queueFileURL: queueFile
        )
        await reader.loadPersistedState()
        let queuedForReader = await reader.pendingListenCount
        #expect(queuedForReader == 1)
    }

    @Test("an unreadable queue file is replaced by an empty queue")
    func unreadableFileYieldsEmptyQueue() async throws {
        let queueFile = scratchQueueFile()
        defer { try? FileManager.default.removeItem(at: queueFile) }
        try Data("not valid json [ {".utf8).write(to: queueFile)

        let fresh = ListenBrainzService(
            client: ListenBrainzClient(transport: QueueScriptTransport()),
            keychain: SubmitMockKeychain(),
            userDefaults: scratchDefaults(),
            queueFileURL: queueFile
        )
        await fresh.loadPersistedState()
        let queued = await fresh.pendingListenCount
        #expect(queued == 0)
    }
}

// MARK: - Queue enqueue behaviour

@Suite("Queue enqueue behaviour")
struct QueueEnqueueTests {

    /// Saves a token, lets every later request fail with `submitStatus`,
    /// runs `trigger`, and reports how many listens ended up queued.
    private func queuedCount(
        whenSubmitsReturn submitStatus: Int,
        after trigger: (ListenBrainzService) async -> Void
    ) async throws -> Int {
        let queueFile = scratchQueueFile()
        defer { try? FileManager.default.removeItem(at: queueFile) }
        let service = try await scrobblingService(
            over: QueueScriptTransport.acceptingToken(fallback: submitStatus),
            queueFile: queueFile
        )
        await trigger(service)
        return await service.pendingListenCount
    }

    /// A 5xx answer may clear up, so the listen is kept; 401 and other 4xx answers will not,
    /// so the listen is dropped.
    @Test("a failed listen is queued only when its status may clear up", arguments: [
        (503, 1),
        (401, 0),
        (400, 0),
    ])
    func thresholdFailureQueuing(_ submitStatus: Int, _ expectedQueued: Int) async throws {
        let queued = try await queuedCount(whenSubmitsReturn: submitStatus) { scrobbler in
            await scrobbler.notifyScrobbleThreshold(song: kidATrack(), startDate: Date())
        }
        #expect(queued == expectedQueued)
    }

    @Test("a failed playing_now is never queued, even on a 5xx")
    func playingNowNeverQueued() async throws {
        let queued = try await queuedCount(whenSubmitsReturn: 503) { scrobbler in
            await scrobbler.notifyTrackStarted(song: kidATrack())
        }
        #expect(queued == 0)
    }

    @Test("nothing is queued while scrobbling is switched off")
    func nothingQueuedWhileDisabled() async throws {
        let queued = try await queuedCount(whenSubmitsReturn: 503) { scrobbler in
            await scrobbler.disableScrobbling()
            await scrobbler.notifyScrobbleThreshold(song: kidATrack(), startDate: Date())
        }
        #expect(queued == 0)
    }
}

// MARK: - Queue flush behaviour

@Suite("Queue flush behaviour")
struct QueueFlushTests {

    @Test("a flush posts an import carrying each queued listened_at, oldest first")
    func flushSendsImportBatch() async throws {
        let queueFile = scratchQueueFile()
        defer { try? FileManager.default.removeItem(at: queueFile) }
        let firstPlay = Date(timeIntervalSince1970: 1_700_000_000)
        let secondPlay = Date(timeIntervalSince1970: 1_700_000_100)
        // Token check 200; both single submissions 503 (queued); the import 200 (flushed).
        let transport = QueueScriptTransport.acceptingToken(then: [503, 503, 200])
        let scrobbler = try await scrobblingService(over: transport, queueFile: queueFile)
        for play in [firstPlay, secondPlay] {
            await scrobbler.notifyScrobbleThreshold(song: kidATrack(), startDate: play)
        }
        #expect(await scrobbler.pendingListenCount == 2)

        await scrobbler.flushOfflineQueue()
        #expect(await scrobbler.pendingListenCount == 0)

        let importRequest = try #require(transport.requests.last)
        let document = try decodedBody(of: importRequest)
        #expect(document?["listen_type"] as? String == "import")
        let listens = document?["payload"] as? [[String: Any]]
        #expect(listens?.count == 2)
        #expect((listens?[0])?["listened_at"] as? Int == Int(firstPlay.timeIntervalSince1970))
        #expect((listens?[1])?["listened_at"] as? Int == Int(secondPlay.timeIntervalSince1970))
    }

    @Test("flushed listens carry submission_client, media_player and duration_ms")
    func flushCarriesClientInfo() async throws {
        let queueFile = scratchQueueFile()
        defer { try? FileManager.default.removeItem(at: queueFile) }
        let transport = QueueScriptTransport.acceptingToken(then: [503, 200])
        let scrobbler = try await scrobblingService(over: transport, queueFile: queueFile)
        await scrobbler.notifyScrobbleThreshold(song: kidATrack(duration: 154), startDate: Date())
        await scrobbler.flushOfflineQueue()

        let listens = try decodedBody(of: transport.requests.last)?["payload"] as? [[String: Any]]
        let trackMetadata = listens?.first?["track_metadata"] as? [String: Any]
        let extras = trackMetadata?["additional_info"] as? [String: Any]
        #expect(extras?["submission_client"] as? String == "Luma")
        #expect(extras?["media_player"] as? String == "Luma")
        #expect(extras?["duration_ms"] as? Int == 154_000)
    }

    @Test("a successful flush leaves the queue empty")
    func successfulFlushEmptiesQueue() async throws {
        let queueFile = scratchQueueFile()
        defer { try? FileManager.default.removeItem(at: queueFile) }
        let transport = QueueScriptTransport.acceptingToken(then: [503, 200])
        let scrobbler = try await scrobblingService(over: transport, queueFile: queueFile)
        await scrobbler.notifyScrobbleThreshold(song: kidATrack(), startDate: Date())
        #expect(await scrobbler.pendingListenCount == 1)
        await scrobbler.flushOfflineQueue()
        #expect(await scrobbler.pendingListenCount == 0)
    }

    @Test("a failed flush keeps the queued listen")
    func failedFlushKeepsQueue() async throws {
        let queueFile = scratchQueueFile()
        defer { try? FileManager.default.removeItem(at: queueFile) }
        let transport = QueueScriptTransport.acceptingToken(then: [503], fallback: 503)
        let scrobbler = try await scrobblingService(over: transport, queueFile: queueFile)
        await scrobbler.notifyScrobbleThreshold(song: kidATrack(), startDate: Date())
        await scrobbler.flushOfflineQueue()
        let remaining = await scrobbler.pendingListenCount
        #expect(remaining == 1)
    }

    @Test("flushing an empty queue sends no request")
    func emptyQueueSendsNothing() async throws {
        let queueFile = scratchQueueFile()
        defer { try? FileManager.default.removeItem(at: queueFile) }
        let transport = QueueScriptTransport.acceptingToken()
        let scrobbler = try await scrobblingService(over: transport, queueFile: queueFile)
        await scrobbler.flushOfflineQueue()
        // The token check is the only request; no import was attempted.
        #expect(transport.requests.count == 1)
    }

    @Test("switching scrobbling off holds back the flush of already queued listens")
    func disabledScrobblingBlocksFlush() async throws {
        let queueFile = scratchQueueFile()
        defer { try? FileManager.default.removeItem(at: queueFile) }
        let transport = QueueScriptTransport.acceptingToken(then: [503])
        let scrobbler = try await scrobblingService(over: transport, queueFile: queueFile)
        await scrobbler.notifyScrobbleThreshold(song: kidATrack(), startDate: Date())
        await scrobbler.disableScrobbling()
        await scrobbler.flushOfflineQueue()

        // The queue is untouched and no import went out.
        let remaining = await scrobbler.pendingListenCount
        #expect(remaining == 1)
        #expect(transport.requests.count == 2)  // token check + the failed single submission
    }
}

// MARK: - clearScrobblingToken clears queue

@Suite("clearScrobblingToken clears queue")
struct ClearTokenQueueTests {

    @Test("clearing the token empties the queue and deletes its file")
    func clearingTokenDiscardsQueue() async throws {
        let queueFile = scratchQueueFile()
        defer { try? FileManager.default.removeItem(at: queueFile) }
        let transport = QueueScriptTransport.acceptingToken(then: [503])
        let scrobbler = try await scrobblingService(over: transport, queueFile: queueFile)
        await scrobbler.notifyScrobbleThreshold(song: kidATrack(), startDate: Date())
        #expect(await scrobbler.pendingListenCount == 1)
        #expect(FileManager.default.fileExists(atPath: queueFile.path))

        await scrobbler.clearScrobblingToken()
        #expect(await scrobbler.pendingListenCount == 0)
        #expect(!FileManager.default.fileExists(atPath: queueFile.path))
    }
}
