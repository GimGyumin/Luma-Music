// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
@testable import Luma

// MARK: - Fixtures

/// The smallest PNG there is (one grey pixel); both UIImage and NSImage decode it.
private let tinyPNG = Data(
    base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVQI12NgAAAAAgAB4iG8MwAAAABJRU5ErkJggg=="
)!

/// Bytes that no image decoder accepts.
private let garbageBytes = Data("not_an_image".utf8)

private let coverURL = URL(string: "https://coverartarchive.org/release/test/cover.jpg")!

private let ninetyDays: TimeInterval = 90 * 24 * 3600

// MARK: - Fake fetchers

/// Answers every request with the same canned outcome and counts how often it was asked.
@MainActor
private final class TallyFetcher: ExternalArtworkFetcher {
    private(set) var requests = 0
    private let outcome: Result<Data, any Error>

    init(answering payload: Data) {
        outcome = .success(payload)
    }

    init(failingWith error: any Error) {
        outcome = .failure(error)
    }

    nonisolated func fetchData(from url: URL) async throws -> Data {
        try await serve()
    }

    private func serve() throws -> Data {
        requests += 1
        return try outcome.get()
    }
}

/// The first request hangs until its task is cancelled; every later request succeeds at once.
private actor HangingFirstFetcher: ExternalArtworkFetcher {
    private(set) var requests = 0
    private let payload: Data
    private var parked: CheckedContinuation<Data, any Error>?

    init(payload: Data) {
        self.payload = payload
    }

    func fetchData(from url: URL) async throws -> Data {
        requests += 1
        if requests > 1 { return payload }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                parked = continuation
            }
        } onCancel: {
            Task { await self.releaseParked() }
        }
    }

    private func releaseParked() {
        let waiting = parked
        parked = nil
        waiting?.resume(throwing: CancellationError())
    }
}

/// Takes a tenth of a second per request, long enough for callers to pile up.
private actor SlowFetcher: ExternalArtworkFetcher {
    private(set) var requests = 0
    private let payload: Data

    init(payload: Data) {
        self.payload = payload
    }

    func fetchData(from url: URL) async throws -> Data {
        requests += 1
        try await Task.sleep(for: .milliseconds(100))
        return payload
    }
}

// MARK: - Helpers

/// A brand-new empty folder under the temporary directory.
private func scratchFolder() throws -> URL {
    let files = FileManager.default
    let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

private func discard(_ folder: URL) {
    try? FileManager.default.removeItem(at: folder)
}

private func entries(of folder: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: folder.path)
}

private func artworkCache(
    in folder: URL,
    fetcher: (any ExternalArtworkFetcher)? = nil,
    ttl: TimeInterval = 90 * 24 * 3600,
    diskLimit: Int64 = 100 * 1024 * 1024
) -> ExternalArtworkCache {
    ExternalArtworkCache(cacheDirectory: folder, fetcher: fetcher, ttl: ttl, maxSizeBytes: diskLimit)
}

/// Whether the cache produces an image for the test cover URL.
private func loadsCover(_ artwork: ExternalArtworkCache) async -> Bool {
    await artwork.image(for: coverURL) != nil
}

// MARK: - Tests

@Suite("ExternalArtworkCache")
struct ExternalArtworkCacheTests {

    @Test("Twenty simultaneous requests trigger one download and one decode")
    func simultaneousRequestsShareOneFetch() async throws {
        let folder = try scratchFolder()
        defer { discard(folder) }
        let fetcher = SlowFetcher(payload: tinyPNG)
        let artwork = artworkCache(in: folder, fetcher: fetcher)
        let target = coverURL

        let loaded = await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<20 {
                group.addTask { await artwork.image(for: target) != nil }
            }
            var outcomes: [Bool] = []
            for await gotImage in group {
                outcomes.append(gotImage)
            }
            return outcomes.filter { $0 }.count
        }

        #expect(loaded == 20)
        #expect(await fetcher.requests == 1)
    }

    @Test("Dropping the memory cache still leaves the disk copy for offline use")
    func diskCopySurvivesMemoryPurge() async throws {
        let folder = try scratchFolder()
        defer { discard(folder) }
        let fetcher = TallyFetcher(answering: tinyPNG)
        let artwork = artworkCache(in: folder, fetcher: fetcher)

        #expect(await loadsCover(artwork))
        await artwork.clearMemoryCache()
        #expect(await loadsCover(artwork))
        #expect(fetcher.requests == 1)
    }

    @Test("Undecodable downloads are neither kept nor remembered, so they are retried")
    func undecodableDownloadIsRetried() async throws {
        let folder = try scratchFolder()
        defer { discard(folder) }
        let fetcher = TallyFetcher(answering: garbageBytes)
        let artwork = artworkCache(in: folder, fetcher: fetcher)

        #expect(await loadsCover(artwork) == false)
        #expect(await loadsCover(artwork) == false)
        #expect(fetcher.requests == 2)
        #expect(try entries(of: folder).isEmpty)
    }

    // MARK: Memory cache

    @Test("An image bigger than the memory budget is handed out but not kept")
    func imageOverMemoryBudgetIsNotKept() async throws {
        let folder = try scratchFolder()
        defer { discard(folder) }
        let fetcher = TallyFetcher(answering: tinyPNG)
        let artwork = ExternalArtworkCache(cacheDirectory: folder, fetcher: fetcher, ttl: 0, maxMemoryBytes: 1)

        #expect(await loadsCover(artwork))
        #expect(await loadsCover(artwork))
        #expect(fetcher.requests == 2)
    }

    @Test("Clearing everything waits for in-flight downloads so the disk stays empty")
    func clearAllDuringDownloadKeepsDiskEmpty() async throws {
        let folder = try scratchFolder()
        defer { discard(folder) }
        let fetcher = HangingFirstFetcher(payload: tinyPNG)
        let artwork = artworkCache(in: folder, fetcher: fetcher)

        let inFlight = Task { await loadsCover(artwork) }
        while await fetcher.requests == 0 {
            await Task.yield()
        }
        await artwork.clearAll()

        #expect(await inFlight.value == false)
        #expect(try entries(of: folder).isEmpty)
        #expect(await loadsCover(artwork))
        #expect(await fetcher.requests == 2)
    }

    @Test("A second request for the same URL is answered from memory")
    func secondRequestHitsMemory() async throws {
        let folder = try scratchFolder()
        let fetcher = TallyFetcher(answering: tinyPNG)
        let artwork = artworkCache(in: folder, fetcher: fetcher)

        _ = await loadsCover(artwork)   // downloads, then keeps it in memory
        _ = await loadsCover(artwork)   // served from memory

        #expect(fetcher.requests == 1)
    }

    // MARK: Disk cache

    @Test("A fresh disk copy is used without downloading again")
    func freshDiskCopyAvoidsDownload() async throws {
        let folder = try scratchFolder()

        // A first cache instance writes the file.
        let warmFetcher = TallyFetcher(answering: tinyPNG)
        _ = await loadsCover(artworkCache(in: folder, fetcher: warmFetcher))
        #expect(warmFetcher.requests == 1)

        // A second instance starts with empty memory and a fetcher that would fail.
        let brokenFetcher = TallyFetcher(failingWith: URLError(.timedOut))
        let found = await loadsCover(artworkCache(in: folder, fetcher: brokenFetcher))

        #expect(found)
        #expect(brokenFetcher.requests == 0)
    }

    @Test("An expired disk copy is downloaded and written again")
    func expiredDiskCopyIsDownloadedAgain() async throws {
        let folder = try scratchFolder()

        // Put a copy on disk first.
        let warmFetcher = TallyFetcher(answering: tinyPNG)
        _ = await loadsCover(artworkCache(in: folder, fetcher: warmFetcher))

        // With a zero TTL every disk copy already counts as expired.
        let refetcher = TallyFetcher(answering: tinyPNG)
        _ = await loadsCover(artworkCache(in: folder, fetcher: refetcher, ttl: 0))

        #expect(refetcher.requests == 1)
    }

    // MARK: Download failure

    @Test("A failed download returns no image and leaves the disk untouched")
    func failedDownloadWritesNothing() async throws {
        let folder = try scratchFolder()
        let fetcher = TallyFetcher(failingWith: URLError(.badServerResponse))
        let artwork = artworkCache(in: folder, fetcher: fetcher)

        let found = await loadsCover(artwork)

        #expect(found == false)
        #expect(try entries(of: folder).isEmpty)
    }

    // MARK: Garbage collection — age

    @Test("Garbage collection deletes files past the TTL and keeps recent ones")
    func collectionDropsOnlyExpiredFiles() async throws {
        let folder = try scratchFolder()
        let files = FileManager.default

        let recentA = folder.appendingPathComponent("valid1.jpg")
        let recentB = folder.appendingPathComponent("valid2.jpg")
        let stale = folder.appendingPathComponent("expired.jpg")
        for file in [recentA, recentB, stale] {
            try Data("img".utf8).write(to: file)
        }

        // Make the stale file look 100 days old.
        let hundredDaysAgo = Date(timeIntervalSinceNow: -100 * 24 * 3600)
        try files.setAttributes([.modificationDate: hundredDaysAgo], ofItemAtPath: stale.path)

        await artworkCache(in: folder, ttl: ninetyDays).runGarbageCollection()

        #expect(files.fileExists(atPath: recentA.path))
        #expect(files.fileExists(atPath: recentB.path))
        #expect(!files.fileExists(atPath: stale.path))
    }

    // MARK: Garbage collection — size

    @Test("Garbage collection deletes the oldest files until the folder fits the size limit")
    func collectionTrimsOldestOverSizeLimit() async throws {
        let folder = try scratchFolder()
        let files = FileManager.default
        let fileURL = { (index: Int) in folder.appendingPathComponent("file\(index).jpg") }

        // Five 30-byte files (150 bytes) against a 100-byte limit. Nothing is past the TTL,
        // so the size pass drops file1 (→ 120) and file2 (→ 90) and then stops.
        for index in 1...5 {
            try Data(repeating: UInt8(index), count: 30).write(to: fileURL(index))
            // One hour apart: file1 is the oldest, file5 the newest.
            let touched = Date(timeIntervalSinceNow: TimeInterval(index - 6) * 3600)
            try files.setAttributes([.modificationDate: touched], ofItemAtPath: fileURL(index).path)
        }

        await artworkCache(in: folder, ttl: ninetyDays, diskLimit: 100).runGarbageCollection()

        let survivors = (1...5).filter { files.fileExists(atPath: fileURL($0).path) }
        #expect(survivors == [3, 4, 5])
    }
}
