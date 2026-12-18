// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import SwiftData
import SwiftSonic
import Testing
import Synchronization
@testable import Luma


struct OfflineAccountFixture {
    let root: URL
    let model: ModelContainer
    let server: MockServerService
    let transport: ScriptedOfflineTransport
    let identity: MediaIdentityService
    let downloads: DownloadService
    let library: LibraryService
    let radio: RadioService
}

@MainActor
protocol OfflineAccountSuite {}

@MainActor
extension OfflineAccountSuite {
    func account(_ name: String) -> ServerSnapshot {
        ServerSnapshot(from: ServerConfig(displayName: name, baseURL: "https://\(name).example.invalid", username: name))
    }

    func activate(_ name: String, _ f: OfflineAccountFixture, snapshot: ServerSnapshot? = nil) {
        f.server.state.activeServer = snapshot ?? account(name)
        f.server.musicClient = SwiftSonicClient(configuration: ServerConfiguration(
            serverURL: URL(string: "https://\(name).example.invalid")!, username: name, password: name),
            transport: f.transport, retryPolicy: .none)
        f.server.credentials = ServerCredentials(password: name, customHeaders: ["X-Account": name])
    }

    func fixture() throws -> OfflineAccountFixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("downloads"), withIntermediateDirectories: true)
        let model = try ModelContainer.luma(inMemory: true)
        let server = MockServerService()
        let transport = ScriptedOfflineTransport()
        let identity = MediaIdentityService(modelContainer: model)
        let downloads = DownloadService(serverService: server, modelContainer: model, toastService: ToastService(),
            mediaIdentityService: identity, journal: BackgroundDownloadJournal(directory: root.appendingPathComponent("journal")), storageDirectory: root)
        let result = OfflineAccountFixture(root: root, model: model, server: server, transport: transport, identity: identity,
            downloads: downloads, library: LibraryService(serverService: server, modelContainer: model,
                downloadService: downloads, statsService: StatsService(modelContainer: model)), radio: RadioService(serverService: server))
        activate("a", result)
        return result
    }

    func waitUntil(_ condition: () async -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !(await condition()), ContinuousClock.now < deadline { await Task.yield() }
        try #require(await condition())
    }

    func read(_ endpoint: String, _ f: OfflineAccountFixture) async throws -> String? {
        switch endpoint {
        case "getArtist": return try await f.library.artist(id: "same").name
        case "getArtistInfo2": return try await f.library.getArtistInfo(forArtistID: "same", count: 1).musicBrainzId
        case "getAlbumList2": return try await f.library.allAlbums().first?.name
        case "getStarred2": return try await f.library.getStarred2().song?.first?.title
        case "getInternetRadioStations": return try await f.radio.listStations().first?.name
        default: return try await f.library.album(id: "same").name
        }
    }


    func storage(_ f: OfflineAccountFixture) -> StorageManagementService {
        StorageManagementService(modelContainer: f.model, cacheService: MockCacheService(), downloadService: f.downloads,
            externalArtworkCache: ExternalArtworkCache(cacheDirectory: f.root.appendingPathComponent("external")),
            artworkImageCache: ArtworkImageCache(downloadService: f.downloads, libraryService: f.library, serverService: f.server),
            dominantColorExtractor: DominantColorExtractor(), coverArtsDirectory: f.root.appendingPathComponent("coverarts"))
    }
}

nonisolated final class StubImageProtocol: URLProtocol, @unchecked Sendable {
    private static let count = Mutex(0)
    static var requestCount: Int { count.withLock { $0 } }
    static func reset() { count.withLock { $0 = 0 } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.count.withLock { $0 += 1 }
        let bytes = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVQI12NgAAAAAgAB4iG8MwAAAABJRU5ErkJggg==")!
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "image/png"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: bytes)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

actor ScriptedOfflineTransport: HTTPTransport {
    private var holds = Set<String>()
    private var pending: [String: CheckedContinuation<Void, Never>] = [:]
    private var counts: [String: Int] = [:]
    private var paging: Bool?
    func hold(host: String, endpoint: String) { holds.insert(host + ":" + endpoint) }
    func isHeld(host: String, endpoint: String) -> Bool { pending[host + ":" + endpoint] != nil }
    func release(host: String, endpoint: String) { pending.removeValue(forKey: host + ":" + endpoint)?.resume() }
    func count(host: String, endpoint: String) -> Int { counts[host + ":" + endpoint] ?? 0 }
    func setPaging(repeating: Bool) { paging = repeating }
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!
        let host = String((url.host ?? "a").prefix(1))
        let endpoint = url.deletingPathExtension().lastPathComponent
        let key = host + ":" + endpoint
        counts[key, default: 0] += 1
        if holds.remove(key) != nil { await withCheckedContinuation { pending[key] = $0 } }
        let offset = Int(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "offset" }?.value ?? "0") ?? 0
        var body: [String: Any] = ["status": "ok", "version": "1.16.1"]
        let songs = (0..<5).map { ["id": "\(host)-\($0)", "title": host, "duration": 1] as [String: Any] }
        let album: [String: Any] = ["id": "same", "name": host, "coverArt": "same", "songCount": 5, "duration": 5, "song": songs]
        switch endpoint {
        case "getAlbum": body["album"] = album
        case "getArtist": body["artist"] = ["id": "same", "name": host, "albumCount": 0]
        case "getArtistInfo2": body["artistInfo2"] = ["musicBrainzId": host]
        case "getStarred2": body["starred2"] = ["song": [["id": "same", "title": host]]]
        case "getInternetRadioStations": body["internetRadioStations"] = ["internetRadioStation": [["id": "same", "name": host, "streamUrl": "https://example.invalid/radio"]]]
        case "getAlbumList2":
            if let repeating = paging {
                let ids = repeating || offset == 0 ? ["1", "2"] : (offset == 2 ? ["3", "4"] : [])
                body["albumList2"] = ["album": ids.map { ["id": $0, "name": $0, "songCount": 0, "duration": 0] as [String: Any] }]
            } else { body["albumList2"] = ["album": offset == 0 ? [album] : []] }
        default: break
        }
        return (try JSONSerialization.data(withJSONObject: ["subsonic-response": body]),
            HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!)
    }
}
