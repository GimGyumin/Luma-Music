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
@testable import Luma

/// A unique directory the caller removes.
nonisolated func temporaryRoot() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
}

/// Yields until a controlled request reaches its suspension point; fails after five seconds.
@MainActor
func waitUntil(_ condition: () async -> Bool) async throws {
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    while !(await condition()), ContinuousClock.now < deadline { await Task.yield() }
    #expect(await condition(), "The controlled request must reach its suspension point")
    try #require(await condition())
}

/// A server snapshot with one starred song, "track".
@MainActor
func starredTrack() throws -> Starred2 {
    try JSONDecoder().decode(Starred2.self, from: Data(#"{"song":[{"id":"track","title":"Track"}]}"#.utf8))
}

/// Real library services over in-memory storage and a scripted Subsonic server.
@MainActor
func libraryServices(at root: URL) throws -> (ModelContainer, MockServerService, SubsonicFixtureTransport, DownloadService, PlaylistService) {
    let model = try ModelContainer.luma(inMemory: true)
    let transport = SubsonicFixtureTransport()
    let server = MockServerService()
    server.state.activeServer = ServerSnapshot(from: ServerConfig(displayName: "Test", baseURL: "https://example.invalid", username: "test"))
    server.musicClient = SwiftSonicClient(configuration: ServerConfiguration(serverURL: URL(string: "https://example.invalid")!,
        username: "test", password: "test"), transport: transport, retryPolicy: .none)
    server.credentials = ServerCredentials(password: "test", customHeaders: [:])
    let downloads = DownloadService(serverService: server, modelContainer: model, toastService: ToastService(),
        journal: BackgroundDownloadJournal(directory: root.appendingPathComponent("journal")), storageDirectory: root)
    return (model, server, transport, downloads, PlaylistService(serverService: server, modelContainer: model, downloadService: downloads))
}

actor SubsonicFixtureTransport: HTTPTransport {
    var starred = true
    private var hold = false
    private var pending: CheckedContinuation<Void, Never>?
    var isHeld: Bool { pending != nil }
    func holdNextStarred() { hold = true }
    func release() { pending?.resume(); pending = nil }
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let endpoint = request.url!.deletingPathExtension().lastPathComponent
        var payload: [String: Any] = ["status": "ok", "version": "1.16.1"]
        if endpoint == "getPlaylist" || endpoint == "createPlaylist" {
            payload["playlist"] = ["id": "shared", "name": "Fixture", "songCount": 2, "duration": 120,
                "entry": [["id": "track", "title": "Track"], ["id": "track", "title": "Track"]]]
        }
        if endpoint == "getStarred2" {
            payload["starred2"] = ["song": starred ? [["id": "track", "title": "Track"]] : []]
            if hold { hold = false; await withCheckedContinuation { pending = $0 } }
        }
        if endpoint == "unstar" { starred = false }
        if endpoint == "star" { starred = true }
        return (try JSONSerialization.data(withJSONObject: ["subsonic-response": payload]),
            HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!)
    }
}
