// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import SwiftData
import SwiftSonic
import AudioStreaming
import Testing
@testable import Luma


struct AccountFixture {
    let root: URL
    let model: ModelContainer
    let server: MockServerService
    let transport: ScriptedAccountTransport
    let downloads: DownloadService
    let playlists: PlaylistService
}

@MainActor
protocol AccountScopedSuite {}

@MainActor
extension AccountScopedSuite {

    func fixture() throws -> AccountFixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("downloads"), withIntermediateDirectories: true)
        let model = try ModelContainer.luma(inMemory: true)
        let server = MockServerService()
        let transport = ScriptedAccountTransport()
        server.state.activeServer = account("a")
        server.musicClient = client("a", transport: transport)
        server.credentials = ServerCredentials(password: "a", customHeaders: ["X-Account": "a"])
        let downloads = DownloadService(serverService: server, modelContainer: model, toastService: ToastService(),
            journal: BackgroundDownloadJournal(directory: root.appendingPathComponent("journal")), storageDirectory: root)
        return AccountFixture(root: root, model: model, server: server, transport: transport, downloads: downloads,
            playlists: PlaylistService(serverService: server, modelContainer: model, downloadService: downloads))
    }


    func account(_ name: String) -> ServerSnapshot {
        ServerSnapshot(from: ServerConfig(displayName: name, baseURL: "https://\(name).example.invalid", username: name))
    }

    func client(_ name: String, transport: ScriptedAccountTransport) -> SwiftSonicClient {
        SwiftSonicClient(configuration: ServerConfiguration(serverURL: URL(string: "https://\(name).example.invalid")!,
            username: name, password: name), transport: transport, retryPolicy: .none)
    }

    func waitUntil(_ condition: () async -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !(await condition()), ContinuousClock.now < deadline { await Task.yield() }
        try #require(await condition(), "Request did not reach the controlled suspension point")
    }

    func viewModel(_ f: AccountFixture) -> PlaylistDetailViewModel {
        PlaylistDetailViewModel(playlistId: "shared", libraryService: SearchLibraryStub(), downloadService: f.downloads,
            playlistService: f.playlists, toastService: ToastService(), serverState: f.server.state)
    }

    func insertPlaylist(_ f: AccountFixture, sid: UUID, id: String = "shared", songs: [String]) {
        f.model.mainContext.insert(DownloadedPlaylist(playlistId: id, serverId: sid, name: id,
            tracksCount: songs.count, totalTracksCount: songs.count, songIds: songs))
    }


    /// A developer's saved playback method (a Jellyfin route) must not reach these fixtures.
    func isolatedSettings() -> StreamingSettings {
        let suite = "AccountScopedSuite.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return StreamingSettings(defaults: defaults)
    }


    /// A Jellyfin API transcode cannot start at a position; its stand-in can.
}

actor ScriptedAccountTransport: HTTPTransport {
    private var heldEndpoint: String?
    private var failHeld = false
    private var pending: CheckedContinuation<Void, Never>?
    private(set) var endpoints: [String] = []
    private(set) var removedIndices: [[Int]] = []
    private(set) var reorderedIDs: [[String]] = []
    var isHeld: Bool { pending != nil }
    func hold(_ endpoint: String, failing: Bool = false) { heldEndpoint = endpoint; failHeld = failing }
    func release() { pending?.resume(); pending = nil }
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!
        let endpoint = url.deletingPathExtension().lastPathComponent
        endpoints.append(endpoint)
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let removes = query.filter { $0.name == "songIndexToRemove" }.compactMap { $0.value.flatMap(Int.init) }
        if !removes.isEmpty { removedIndices.append(removes) }
        let songs = query.filter { $0.name == "songId" }.compactMap(\.value)
        if endpoint == "createPlaylist", !songs.isEmpty { reorderedIDs.append(songs) }
        var payload: [String: Any] = ["status": "ok", "version": "1.16.1"]
        if endpoint == "getPlaylists" { payload["playlists"] = ["playlist": []] }
        if endpoint == "getPlaylist" || endpoint == "createPlaylist" {
            payload["playlist"] = ["id": "shared", "name": "Fixture", "songCount": 2, "duration": 120,
                "entry": [["id": "a", "title": "A"], ["id": "b", "title": "B"]]]
        }
        if endpoint == heldEndpoint {
            heldEndpoint = nil
            if failHeld { payload = ["status": "failed", "version": "1.16.1", "error": ["code": 0, "message": "Fixture failure"]] }
            await withCheckedContinuation { pending = $0 }
        }
        return (try JSONSerialization.data(withJSONObject: ["subsonic-response": payload]),
            HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!)
    }
}
