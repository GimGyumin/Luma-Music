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

@Suite("Durable background downloads") @MainActor
struct BackgroundDownloadRecoveryTests {
    private func record(server: UUID = UUID(), format: CacheFormat = .matchStream) -> BackgroundDownloadJournal.Record {
        .init(song: DisplayableSong(id: "track", title: "Recovery", audioFormat: "mp3").asSong(),
              serverID: server, format: format, albumCoverArtID: "album-cover",
              expectedOriginalSize: nil, originalContainer: nil)
    }

    @Test func duplicateCompletionPreservesTheStagedPayloadAndItsMetadata() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = BackgroundDownloadJournal(directory: root)
        let intent = record()
        let bytes = try stage(intent, in: journal, directory: root)
        let duplicate = root.appendingPathComponent("duplicate")
        try Data([1, 2, 3]).write(to: duplicate)
        let response = URLResponse(url: duplicate, mimeType: "audio/aac", expectedContentLength: 3, textEncodingName: nil)
        let staged = try journal.stage(id: intent.id, file: duplicate, response: response)
        let completed = try #require(journal.completed().first)
        #expect(try Data(contentsOf: staged) == bytes)
        #expect(completed.response.mimeType == "audio/mpeg")
        #expect(completed.response.expectedContentLength == Int64(bytes.count))
    }

    @Test func relaunchFinishesAnOriginalDownloadOverAnExistingTranscode() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try ModelContainer.luma(inMemory: true)
        let server = MockServerService()
        let snapshot = ServerSnapshot(from: ServerConfig(displayName: "Test", baseURL: "https://example.invalid", username: "test"))
        server.state.activeServer = snapshot
        server.state.isOnline = false
        let journal = BackgroundDownloadJournal(directory: root.appendingPathComponent("journal"))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        _ = try stage(record(server: snapshot.id, format: .mp3_192), in: journal, directory: root)
        let downloads = DownloadService(serverService: server, modelContainer: model,
            toastService: ToastService(), journal: journal, storageDirectory: root)
        await downloads.recoverBackgroundDownloads()
        let transcode = try #require(await downloads.downloadedURL(forSongId: "track", serverId: snapshot.id))
        #expect(await downloads.downloadedOriginalURL(forSongId: "track", serverId: snapshot.id) == nil)

        let originalBytes = try stage(record(server: snapshot.id, format: .flacOriginal), in: journal, directory: root)
        await downloads.recoverBackgroundDownloads()
        await downloads.recoverBackgroundDownloads()
        let original = try #require(await downloads.downloadedOriginalURL(forSongId: "track", serverId: snapshot.id))
        #expect(original != transcode)
        #expect(try Data(contentsOf: original) == originalBytes)
        #expect(journal.completed().isEmpty)
        #expect(try ModelContext(model).fetchCount(FetchDescriptor<DownloadedTrack>()) == 1)
    }

    private func stage(_ record: BackgroundDownloadJournal.Record, in journal: BackgroundDownloadJournal,
                       directory: URL) throws -> Data {
        try journal.insert(record)
        let source = LumaTestResources.fixture("Fixtures/SilentMP3.mp3", sourceFile: #filePath)
        let bytes = try Data(contentsOf: source)
        let file = directory.appendingPathComponent("incoming-\(UUID()).mp3")
        try bytes.write(to: file)
        let response = URLResponse(url: URL(string: "https://example.invalid/stream?token=secret")!,
            mimeType: "audio/mpeg", expectedContentLength: bytes.count, textEncodingName: nil)
        _ = try journal.stage(id: record.id, file: file, response: response)
        return bytes
    }

    @Test func completedPayloadAndMetadataSurviveANewJournalInstance() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = BackgroundDownloadJournal(directory: root)
        let intent = record()
        let bytes = try stage(intent, in: journal, directory: root)
        let restored = BackgroundDownloadJournal(directory: root)
        let saved = try #require(restored.completed().first)
        #expect(saved.song.title == "Recovery")
        #expect(saved.albumCoverArtID == "album-cover")
        #expect(saved.response.mimeType == "audio/mpeg")
        #expect(try Data(contentsOf: restored.payloadURL(saved.id)) == bytes)
        let metadata = try String(contentsOf: root.appendingPathComponent("\(intent.id.uuidString).json"), encoding: .utf8)
        #expect(!metadata.contains("secret"))
        #expect(!metadata.contains("example.invalid"))
    }

    @Test func incompleteAndCancelledTransfersCannotReappear() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = BackgroundDownloadJournal(directory: root)
        let intent = record()
        try journal.insert(intent)
        #expect(journal.completed().isEmpty)
        journal.remove(intent.id)
        let file = root.appendingPathComponent("late")
        try Data([1, 2]).write(to: file)
        #expect(throws: (any Error).self) {
            try journal.stage(id: intent.id, file: file, response: URLResponse())
        }
        #expect(journal.completed().isEmpty)
    }

    @Test func relaunchRegistersDownloadsOnceAndResolvesThemOffline() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try ModelContainer.luma(inMemory: true)
        let server = MockServerService()
        let snapshot = ServerSnapshot(from: ServerConfig(displayName: "Test", baseURL: "https://example.invalid", username: "test"))
        server.state.activeServer = snapshot
        server.state.isOnline = false
        let journal = BackgroundDownloadJournal(directory: root.appendingPathComponent("journal"))
        let intent = record(server: snapshot.id)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let bytes = try stage(intent, in: journal, directory: root)
        let downloads = DownloadService(serverService: server, modelContainer: model,
            toastService: ToastService(), journal: journal, storageDirectory: root)
        await downloads.recoverBackgroundDownloads()
        await downloads.recoverBackgroundDownloads()
        let rows = try ModelContext(model).fetch(FetchDescriptor<DownloadedTrack>())
        #expect(rows.count == 1)
        #expect(rows.first?.coverArtId == "album-cover")
        let file = try #require(await downloads.downloadedURL(forSongId: "track", serverId: snapshot.id))
        #expect(try Data(contentsOf: file) == bytes)
        #expect(journal.completed().isEmpty)
        let resolver = MediaResolver(downloadService: downloads, cacheService: MockCacheService(),
            serverService: server, serverState: server.state, streamingSettings: StreamingSettings())
        let source = try await resolver.resolve(songId: "track", serverId: snapshot.id, song: nil)
        #expect(source.isLocal)
        #expect(source.url == file)
        #expect(await downloads.downloadedURL(forSongId: "track", serverId: UUID()) == nil)
    }

    @Test func aDifferentAccountCannotImportCompletedFiles() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = BackgroundDownloadJournal(directory: root)
        _ = try stage(record(), in: journal, directory: root)
        let model = try ModelContainer.luma(inMemory: true)
        let server = MockServerService()
        server.state.activeServer = ServerSnapshot(from: ServerConfig(displayName: "Other", baseURL: "https://other.invalid", username: "test"))
        let downloads = DownloadService(serverService: server, modelContainer: model,
            toastService: ToastService(), journal: journal, storageDirectory: root)
        await downloads.recoverBackgroundDownloads()
        #expect(try ModelContext(model).fetchCount(FetchDescriptor<DownloadedTrack>()) == 0)
        #expect(journal.completed().count == 1)
        await downloads.cancelAllDownloads()
        #expect(journal.completed().isEmpty)
    }

    @Test func targetedLookupPreservesCurrentAndLegacyIDsAndServerScope() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = root.appendingPathComponent("downloads")
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        let file = files.appendingPathComponent("fixture.mp3")
        try Data([1, 2, 3]).write(to: file)
        let model = try ModelContainer.luma(inMemory: true)
        let serverID = UUID()
        let row = DownloadedTrack(songId: "original", currentRemoteID: "current",
            legacyRemoteIDs: ["historic"], serverId: serverID, filePath: "fixture.mp3",
            fileSize: 3, mimeType: "audio/mpeg", title: "Alias")
        model.mainContext.insert(row)
        try model.mainContext.save()
        let downloads = DownloadService(serverService: MockServerService(), modelContainer: model,
            toastService: ToastService(), journal: BackgroundDownloadJournal(directory: root.appendingPathComponent("journal")),
            storageDirectory: root)
        for id in ["original", "current", "historic"] {
            #expect(await downloads.downloadedURL(forSongId: id, serverId: serverID) == file)
            #expect(await downloads.downloadedURL(forSongId: id, serverId: UUID()) == nil)
        }
        // A stale row cannot make an incomplete file playable.
        try Data([1]).write(to: file)
        #expect(await downloads.downloadedURL(forSongId: "current", serverId: serverID) == nil)
    }

    @Test func progressCallbacksAreBoundedAndCompletionIsImmediate() {
        var throttle = DownloadProgressThrottle()
        var emitted = 0
        for i in 0..<1_000 {
            if throttle.shouldEmit(now: Double(i) / 1_000, received: Int64(i), expected: 1_000) { emitted += 1 }
        }
        #expect(emitted == 4)
        let completed = throttle.shouldEmit(now: 0.999, received: 1_000, expected: 1_000)
        #expect(completed)
    }
}
