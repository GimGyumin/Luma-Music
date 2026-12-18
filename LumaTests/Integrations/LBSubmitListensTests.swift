// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
@testable import Luma

// MARK: - Shared test doubles

/// Captures every outgoing request and answers each one with the same canned status and body.
@MainActor
final class RecordingTransport: ListenBrainzTransport {
    private(set) var requests = [URLRequest]()
    private let statusToReturn: Int
    private let bodyToReturn: Data

    init(status: Int = 200, body: Data = .init()) {
        statusToReturn = status
        bodyToReturn = body
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests += [request]
        guard let target = request.url, let response = cannedResponse(for: target) else {
            preconditionFailure("RecordingTransport received a request without a usable URL")
        }
        return (bodyToReturn, response)
    }

    private func cannedResponse(for target: URL) -> HTTPURLResponse? {
        HTTPURLResponse(url: target, statusCode: statusToReturn, httpVersion: "HTTP/1.1", headerFields: nil)
    }
}

/// In-memory keychain: values are JSON-encoded on the way in and decoded on the way out,
/// exactly like the real Keychain wrapper, so type mismatches still surface as errors.
@MainActor
final class SubmitMockKeychain: KeychainServiceProtocol {
    private var entries: [String: Data] = [:]

    func store<T: Codable & Sendable>(_ value: T, forKey key: String) async throws {
        let encoded = try JSONEncoder().encode(value)
        entries.updateValue(encoded, forKey: key)
    }

    func retrieve<T: Codable & Sendable>(_ type: T.Type, forKey key: String) async throws -> T? {
        guard let encoded = entries[key] else { return nil }
        return try JSONDecoder().decode(T.self, from: encoded)
    }

    func delete(forKey key: String) async throws {
        entries.removeValue(forKey: key)
    }
}

// MARK: - Fixtures

private nonisolated let lbRootURL = URL(string: "https://api.listenbrainz.org")!

/// A token-validation success body. The submit endpoints only look at the status code,
/// so the same body is harmless when it answers a submission.
private let tokenCheckBody = Data(#"{"valid":true,"user_name":"alice"}"#.utf8)

private func paranoidAndroid() -> DisplayableSong {
    DisplayableSong(
        id: "s1",
        title: "Paranoid Android",
        artist: "Radiohead",
        albumId: "alb1",
        albumName: "OK Computer",
        artistId: "art1",
        duration: 360,
        trackNumber: 2
    )
}

/// A five-minute track called "T" with only the given artist and nothing else filled in.
private func bareSong(artist: String?) -> DisplayableSong {
    DisplayableSong(id: "s", title: "T", artist: artist, duration: 300)
}

/// Parses a captured request body as a JSON object (a missing body fails to parse).
private func requestJSON(of request: URLRequest) throws -> [String: Any]? {
    try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
}

/// The first entry of the `payload` array in a submit-listens document.
private func leadingListen(in document: [String: Any]?) -> [String: Any]? {
    (document?["payload"] as? [[String: Any]])?.first
}

/// Hands `submit` a client whose transport answers HTTP 200, then returns the first request sent.
private func firstRequest(sentBy submit: (ListenBrainzClient) async throws -> Void) async throws -> URLRequest {
    let recorder = RecordingTransport(status: 200)
    try await submit(ListenBrainzClient(transport: recorder))
    return try #require(recorder.requests.first)
}

/// The request behind a playing-now notification for Paranoid Android.
private func playingNowRequest(rootURL: URL = lbRootURL, token: String = "tok") async throws -> URLRequest {
    let track = LBTrackMetadata(from: paranoidAndroid())
    return try await firstRequest { client in
        try await client.submitPlayingNow(track: track, rootURL: rootURL, token: token)
    }
}

/// The request behind a single listen of `song` at `listenedAt`.
private func singleListenRequest(for song: DisplayableSong, listenedAt: Int) async throws -> URLRequest {
    let track = LBTrackMetadata(from: song)
    return try await firstRequest { client in
        try await client.submitListen(track: track, listenedAt: listenedAt, rootURL: lbRootURL, token: "tok")
    }
}

// MARK: - LBTrackMetadata field mapping

@Suite("LBTrackMetadata — field mapping")
struct LBTrackMetadataTests {

    @Test("title, artist and album name come from the song")
    func copiesSongFields() {
        let metadata = LBTrackMetadata(from: paranoidAndroid())
        #expect(metadata.trackName == "Paranoid Android")
        #expect(metadata.artistName == "Radiohead")
        #expect(metadata.releaseName == "OK Computer")
    }

    @Test("a song without an artist gets an empty artist name")
    func missingArtistBecomesEmpty() {
        let metadata = LBTrackMetadata(from: bareSong(artist: nil))
        #expect(metadata.artistName.isEmpty)
        #expect(metadata.releaseName == nil)
    }
}

// MARK: - submitPlayingNow request shape

@Suite("ListenBrainzClient — submitPlayingNow")
struct LBSubmitPlayingNowTests {

    @Test("playing now is a POST to /1/submit-listens of type playing_now")
    func postsPlayingNowDocument() async throws {
        let request = try await playingNowRequest()
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/1/submit-listens")

        let document = try requestJSON(of: request)
        #expect(document?["listen_type"] as? String == "playing_now")
        let listen = leadingListen(in: document)
        #expect(listen != nil)
        #expect(listen?["listened_at"] == nil)
    }

    @Test("the token travels in the Authorization header")
    func sendsTokenHeader() async throws {
        let request = try await playingNowRequest(token: "secret_token")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Token secret_token")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
    }

    @Test("track_metadata uses snake_case keys")
    func encodesMetadataInSnakeCase() async throws {
        let request = try await playingNowRequest()
        let metadata = try leadingListen(in: requestJSON(of: request))?["track_metadata"] as? [String: Any]
        #expect(metadata?["track_name"] as? String == "Paranoid Android")
        #expect(metadata?["artist_name"] as? String == "Radiohead")
        #expect(metadata?["release_name"] as? String == "OK Computer")
    }

    @Test("a self-hosted root keeps its path prefix")
    func keepsSelfHostedPathPrefix() async throws {
        let request = try await playingNowRequest(rootURL: URL(string: "https://my.server/lb")!)
        #expect(request.url?.absoluteString == "https://my.server/lb/1/submit-listens")
    }
}

// MARK: - submitListen request shape

@Suite("ListenBrainzClient — submitListen")
struct LBSubmitListenTests {

    @Test("a single listen carries listen_type single and its timestamp")
    func postsSingleListenWithTimestamp() async throws {
        let request = try await singleListenRequest(for: paranoidAndroid(), listenedAt: 1_700_000_000)
        let document = try requestJSON(of: request)
        #expect(document?["listen_type"] as? String == "single")
        #expect(leadingListen(in: document)?["listened_at"] as? Int == 1_700_000_000)
    }

    @Test("release_name is left out when the song has no album")
    func omitsReleaseNameWithoutAlbum() async throws {
        let request = try await singleListenRequest(for: bareSong(artist: "A"), listenedAt: 1_000)
        let metadata = try leadingListen(in: requestJSON(of: request))?["track_metadata"] as? [String: Any]
        #expect(metadata?["release_name"] == nil)
    }
}

// MARK: - Gating: nothing submitted when disabled or no token

@Suite("ListenBrainzService — submission gating")
struct LBSubmissionGatingTests {

    /// A service with its own keychain, defaults suite and queue file, sending through `transport`.
    private func isolatedService(over transport: any ListenBrainzTransport) -> ListenBrainzService {
        let scratchQueue = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        let defaultsSuite = UserDefaults(suiteName: "test.submit." + UUID().uuidString)!
        return ListenBrainzService(
            client: ListenBrainzClient(transport: transport),
            keychain: SubmitMockKeychain(),
            userDefaults: defaultsSuite,
            queueFileURL: scratchQueue
        )
    }

    /// An isolated service on which the token "tok" has already been validated and saved.
    private func serviceWithSavedToken(over transport: any ListenBrainzTransport) async throws -> ListenBrainzService {
        let service = isolatedService(over: transport)
        try await service.validateAndSaveScrobblingToken("tok", rootURL: lbRootURL)
        return service
    }

    @Test("track start sends nothing before scrobbling is set up")
    func trackStartIgnoredWhenUnconfigured() async {
        let recorder = RecordingTransport(status: 200)
        await isolatedService(over: recorder).notifyTrackStarted(song: paranoidAndroid())
        #expect(recorder.requests.isEmpty)
    }

    @Test("reaching the threshold sends nothing before scrobbling is set up")
    func thresholdIgnoredWhenUnconfigured() async {
        let recorder = RecordingTransport(status: 200)
        await isolatedService(over: recorder).notifyScrobbleThreshold(song: paranoidAndroid(), startDate: Date())
        #expect(recorder.requests.isEmpty)
    }

    @Test("track start sends nothing once scrobbling is switched off")
    func trackStartIgnoredOnceDisabled() async throws {
        let recorder = RecordingTransport(status: 200, body: tokenCheckBody)
        let service = try await serviceWithSavedToken(over: recorder)
        await service.disableScrobbling()

        let sentBeforeTrackStart = recorder.requests.count
        await service.notifyTrackStarted(song: paranoidAndroid())
        // Only the token check went out; the track start must add nothing.
        #expect(recorder.requests.count == sentBeforeTrackStart)
    }

    @Test("track start is sent when scrobbling is on and a token is saved")
    func trackStartSubmittedWhenEnabled() async throws {
        let recorder = RecordingTransport(status: 200, body: tokenCheckBody)
        let service = try await serviceWithSavedToken(over: recorder)
        await service.notifyTrackStarted(song: paranoidAndroid())

        // The token check comes first, the playing-now submission second.
        let sent = recorder.requests
        #expect(sent.count == 2)
        #expect(sent.last?.url?.path.hasSuffix("/1/submit-listens") == true)
    }
}
