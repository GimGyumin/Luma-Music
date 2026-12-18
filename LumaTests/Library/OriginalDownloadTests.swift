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

@Suite("Original quality downloads", .serialized)
@MainActor
struct OriginalDownloadTests {
    @Test func explicitOriginalDownloadReusesRawTransferAndPreservesBytes() async throws {
        let defaults = UserDefaults.standard
        let formatKey = "luma.streaming.download"
        let savedFormat = defaults.object(forKey: formatKey)
        let savedLossless = defaults.object(forKey: StreamingSettings.losslessAudioKey)
        defaults.set(CacheFormat.aac128.rawValue, forKey: formatKey)
        defaults.set(false, forKey: StreamingSettings.losslessAudioKey)
        defer {
            if let savedFormat { defaults.set(savedFormat, forKey: formatKey) }
            else { defaults.removeObject(forKey: formatKey) }
            if let savedLossless { defaults.set(savedLossless, forKey: StreamingSettings.losslessAudioKey) }
            else { defaults.removeObject(forKey: StreamingSettings.losslessAudioKey) }
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try ModelContainer.luma(inMemory: true)
        let server = MockServerService()
        server.state.activeServer = ServerSnapshot(from: ServerConfig(displayName: "Fixture",
            baseURL: "https://example.invalid", username: "u"))
        server.credentials = ServerCredentials(password: "p", customHeaders: [:])
        let client = SwiftSonicClient(configuration: ServerConfiguration(serverURL: URL(string: "https://example.invalid")!,
            username: "u", password: "p"), retryPolicy: .none)
        server.musicClient = client
        let serverID = try #require(server.state.activeServer?.id)
        let identity = try server.state.requestIdentity(for: serverID)
        let song = try JSONDecoder().decode(Song.self, from: Data(
            #"{"id":"spatial","title":"Fixture","album":"Fixture (Dolby Atmos)","suffix":"mp3","duration":3}"#.utf8))
        let fixture = LumaTestResources.fixture("Fixtures/SilentMP3.mp3", sourceFile: #filePath)
        let bytes = try Data(contentsOf: fixture)
        let source = root.appendingPathComponent("original.mp3")
        try bytes.write(to: source)
        let request = URLRequest(url: try #require(client.streamURL(id: song.id, format: "raw")))
        let coordinator = MediaTransferCoordinator()
        let key = MediaTransferKey(accountID: serverID, revision: identity.revision, songID: song.id, request: request)
        let cached = try CachedMediaTransfer(url: source, response: URLResponse(url: request.url!,
            mimeType: "audio/mpeg", expectedContentLength: bytes.count, textEncodingName: nil))
        try await coordinator.cache(key) { cached }
        let downloads = DownloadService(serverService: server, modelContainer: model, toastService: ToastService(),
            journal: BackgroundDownloadJournal(directory: root.appendingPathComponent("journal")),
            storageDirectory: root, transferCoordinator: coordinator)
        downloads.setOriginalArtworkLoader { _, _ in true }
        // A previously transcoded download must be upgraded, not accepted as an original.
        let old = root.appendingPathComponent("downloads/old.mp3")
        try FileManager.default.createDirectory(at: old.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: old)
        let context = ModelContext(model)
        context.insert(DownloadedTrack(songId: song.id, serverId: serverID, filePath: "old.mp3",
            fileSize: Int64(bytes.count), mimeType: "audio/mpeg", isOriginalAudio: false, title: song.title))
        try context.save()
        #expect(await downloads.downloadedOriginalURL(forSongId: song.id, serverId: serverID) == nil)
        try await downloads.downloadOriginal(song: song, serverId: serverID)
        let url = try #require(await downloads.downloadedOriginalURL(forSongId: song.id, serverId: serverID))
        #expect(try Data(contentsOf: url) == bytes)
        let record = try #require(ModelContext(model).fetch(FetchDescriptor<DownloadedTrack>()).first)
        #expect(record.isOriginalAudio == true)
        #expect(record.songId == song.id)
        // The MP3 fixture checks byte preservation/routing, not Atmos decoding.
    }
}
