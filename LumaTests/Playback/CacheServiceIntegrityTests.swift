// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import SwiftData
import Testing
@testable import Luma

@Suite("Cache service file and record integrity")
@MainActor
struct CacheServiceIntegrityTests {
    @Test func emptyDataCannotReplacePlayableEntry() async throws {
        let container = try ModelContainer.luma(inMemory: true)
        let directory = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = CacheService(modelContainer: container, cacheDirectory: directory)
        let server = UUID()
        let bytes = Data(repeating: 42, count: 100)
        let url = try await cache.store(data: bytes, forSongId: "track", serverId: server, mimeType: "audio/flac")
        await #expect(throws: CocoaError.self) {
            _ = try await cache.store(data: Data(), forSongId: "track", serverId: server, mimeType: "audio/flac")
        }
        #expect(try Data(contentsOf: url) == bytes)
        #expect(await cache.usedBytes == 100)
    }

    @Test func changingCodecRemovesOnlyTheSupersededCacheFile() async throws {
        let container = try ModelContainer.luma(inMemory: true)
        let directory = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = CacheService(modelContainer: container, cacheDirectory: directory)
        let server = UUID()
        let otherServer = UUID()
        let oldURL = try await cache.store(data: Data([1, 2]), forSongId: "track", serverId: server, mimeType: "audio/flac")
        let otherURL = try await cache.store(data: Data([3, 4]), forSongId: "track", serverId: otherServer, mimeType: "audio/flac")
        let newURL = try await cache.store(data: Data([5, 6, 7]), forSongId: "track", serverId: server, mimeType: "audio/mpeg")
        #expect(!FileManager.default.fileExists(atPath: oldURL.path))
        #expect(try Data(contentsOf: newURL) == Data([5, 6, 7]))
        #expect(try Data(contentsOf: otherURL) == Data([3, 4]))
        #expect(await cache.trackCount == 2)
        #expect(await cache.usedBytes == 5)
        await cache.clearAllForServer(server)
        #expect(await cache.trackCount == 1)
        #expect(FileManager.default.fileExists(atPath: otherURL.path))
    }

    @Test func overlappingStoresAndClearsKeepFilesAndRecordsConsistent() async throws {
        let container = try ModelContainer.luma(inMemory: true)
        let directory = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = CacheService(modelContainer: container, cacheDirectory: directory)
        let server = UUID()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 1...60 {
                group.addTask {
                    if index.isMultiple(of: 7) { await cache.clearAudioTracksOnly() }
                    // A raw counter reaches '<' at 60 and correctly trips HTML-response rejection.
                    // Keep varied payload sizes under an audio signature instead.
                    let payload = Data("fLaC".utf8) + Data(repeating: UInt8(index), count: index)
                    _ = try await cache.store(data: payload,
                        forSongId: "track-\(index % 4)", serverId: server, mimeType: "audio/flac")
                }
            }
            try await group.waitForAll()
        }
        let records = try ModelContext(container).fetch(FetchDescriptor<CachedTrack>())
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(Set(files) == Set(records.map(\.filePath)))
        #expect(Set(records.map(\.songId)).count == records.count)
        for record in records {
            let data = try Data(contentsOf: directory.appendingPathComponent(record.filePath))
            #expect(Int64(data.count) == record.fileSize)
        }
    }

    @Test func opaqueCacheIDsRemainInsideTheirDirectoryAndDistinct() async throws {
        let directory = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = CacheService(modelContainer: try ModelContainer.luma(inMemory: true), cacheDirectory: directory)
        let sid = UUID()
        var urls = Set<URL>()
        for id in ["folder/track", "../track", "folder_track", "音楽/곡?#"] {
            let url = try await cache.store(data: Data(id.utf8), forSongId: id, serverId: sid, mimeType: "audio/mpeg")
            #expect(url.deletingLastPathComponent().standardizedFileURL.path == directory.standardizedFileURL.path)
            #expect(await cache.cachedURL(forSongId: id, serverId: sid) == url)
            #expect(try Data(contentsOf: url) == Data(id.utf8))
            urls.insert(url)
        }
        #expect(urls.count == 4)
    }

    @Test func oversizedImportIsRejectedBeforeEvictingExistingAudio() async throws {
        let directory = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = CacheService(modelContainer: try ModelContainer.luma(inMemory: true),
            maxBytes: CacheService.minMaxBytes, cacheDirectory: directory)
        let sid = UUID()
        let existing = try await cache.store(data: Data([1, 2, 3]), forSongId: "keep", serverId: sid, mimeType: "audio/flac")
        let source = directory.appendingPathComponent("oversized-source")
        try Data().write(to: source)
        let handle = try FileHandle(forWritingTo: source)
        try handle.truncate(atOffset: UInt64(CacheService.minMaxBytes + 1))
        try handle.close()
        await #expect(throws: CocoaError.self) {
            _ = try await cache.store(fileAt: source, forSongId: "keep", serverId: sid, mimeType: "audio/flac")
        }
        #expect(await cache.cachedURL(forSongId: "keep", serverId: sid) == existing)
        #expect(try Data(contentsOf: existing) == Data([1, 2, 3]))
        #expect(await cache.trackCount == 1)
        #expect(await cache.usedBytes == 3)
    }
}
