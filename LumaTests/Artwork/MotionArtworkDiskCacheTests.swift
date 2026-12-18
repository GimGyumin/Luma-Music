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

@Suite("Motion artwork disk cache")
struct MotionArtworkDiskCacheTests {
    private func makeCache(
        maxBytes: Int = 1_000_000,
        maxAge: TimeInterval = 3600,
        activeGrace: TimeInterval = 600,
        revalidationInterval: TimeInterval = 6 * 60 * 60,
        revalidator: @escaping MotionArtworkRevalidator = MotionArtworkFileLoader.revalidate
    ) throws -> (MotionArtworkDiskCache, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("luma-motion-cache-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return (MotionArtworkDiskCache(
            directory: root, maximumBytes: maxBytes, maximumAge: maxAge,
            revalidationInterval: revalidationInterval, activeGrace: activeGrace,
            revalidator: revalidator
        ), root)
    }

    private func stage(_ cache: MotionArtworkDiskCache, source: URL, bytes: Int) async throws -> URL {
        let staging = await cache.stage(source: source, aspectRatio: 1)
        try Data(repeating: 0x41, count: bytes).write(to: staging.url)
        let committed = try #require(await cache.commit(staging))
        return committed
    }

    @Test func committedMovieIsServedWithoutNetwork() async throws {
        let (cache, root) = try makeCache()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = URL(string: "https://mvod.itunes.apple.com/artwork/test.m3u8")!
        let committed = try await stage(cache, source: source, bytes: 120)
        #expect(FileManager.default.fileExists(atPath: committed.path))
        #expect(await cache.cachedURL(source: source, aspectRatio: 1, allowsCellular: false) == committed)
    }

    @Test func expiredMovieIsNotServed() async throws {
        let (cache, root) = try makeCache(maxAge: 0.02)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = URL(string: "https://mvod.itunes.apple.com/artwork/old.m3u8")!
        _ = try await stage(cache, source: source, bytes: 80)
        try await Task.sleep(for: .milliseconds(80))
        #expect(await cache.cachedURL(source: source, aspectRatio: 1, allowsCellular: false) == nil)
    }

    @Test func byteBudgetEvictsTheOldestMovie() async throws {
        let (cache, root) = try makeCache(maxBytes: 150, activeGrace: 0)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = URL(string: "https://mvod.itunes.apple.com/artwork/first.m3u8")!
        let second = URL(string: "https://mvod.itunes.apple.com/artwork/second.m3u8")!
        let firstURL = try await stage(cache, source: first, bytes: 100)
        try await Task.sleep(for: .milliseconds(20))
        _ = try await stage(cache, source: second, bytes: 100)
        #expect(!FileManager.default.fileExists(atPath: firstURL.path))
        #expect(await cache.cachedURL(source: first, aspectRatio: 1, allowsCellular: false) == nil)
        #expect(await cache.cachedURL(source: second, aspectRatio: 1, allowsCellular: false) != nil)
    }

    @Test func clearRemovesEveryMovie() async throws {
        let (cache, root) = try makeCache()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = URL(string: "https://mvod.itunes.apple.com/artwork/clear.m3u8")!
        let committed = try await stage(cache, source: source, bytes: 64)
        await cache.removeAll()
        #expect(!FileManager.default.fileExists(atPath: committed.path))
        #expect(await cache.cachedURL(source: source, aspectRatio: 1, allowsCellular: false) == nil)
    }

    @Test func clearRemovesMoviesOnAColdStart() async throws {
        let (cache, root) = try makeCache()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = URL(string: "https://mvod.itunes.apple.com/artwork/cold.m3u8")!
        let movie = try await stage(cache, source: source, bytes: 64)
        let reopened = MotionArtworkDiskCache(directory: root)
        await reopened.removeAll()
        #expect(!FileManager.default.fileExists(atPath: movie.path))
        #expect(await reopened.cachedURL(source: source, aspectRatio: 1, allowsCellular: false) == nil)
    }

    @Test func completedDownloadCannotRepopulateAClearedCache() async throws {
        let (cache, root) = try makeCache()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = URL(string: "https://mvod.itunes.apple.com/artwork/in-flight.mp4")!
        let oldReservation = await cache.stage(source: source, aspectRatio: 1)
        await cache.removeAll()
        let newMovie = try await stage(cache, source: source, bytes: 80)
        try Data(repeating: 0x41, count: 64).write(to: oldReservation.url)
        #expect(await cache.commit(oldReservation) == nil)
        #expect(!FileManager.default.fileExists(atPath: oldReservation.url.path))
        #expect(try Data(contentsOf: newMovie).count == 80)
    }

    @Test func failedReplacementPreservesThePreviousMovie() async throws {
        let (cache, root) = try makeCache()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = URL(string: "https://mvod.itunes.apple.com/artwork/replace.mp4")!
        let movie = try await stage(cache, source: source, bytes: 64)
        let missing = await cache.stage(source: source, aspectRatio: 1)
        #expect(await cache.commit(missing) == nil)
        #expect(await cache.cachedURL(source: source, aspectRatio: 1, allowsCellular: false) == movie)
        #expect(try Data(contentsOf: movie).count == 64)
    }

    @Test func lateDownloadCannotOverwriteAnAlreadyInstalledRevision() async throws {
        let (cache, root) = try makeCache()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = URL(string: "https://mvod.itunes.apple.com/artwork/revision.mp4")!
        let older = await cache.stage(source: source, aspectRatio: 1)
        let newer = await cache.stage(source: source, aspectRatio: 1)
        try Data([1]).write(to: older.url)
        try Data([2]).write(to: newer.url)
        let installed = try #require(await cache.commit(newer, validators: .init(etag: "2", lastModified: nil)))
        #expect(await cache.commit(older, validators: .init(etag: "1", lastModified: nil)) == installed)
        #expect(try Data(contentsOf: installed) == Data([2]))
        #expect(!FileManager.default.fileExists(atPath: older.url.path))
        let manifest = try String(contentsOf: root.appendingPathComponent("manifest.json"), encoding: .utf8)
        #expect(manifest.contains("\"etag\":\"2\""))
    }

    @Test func lateRevalidationCannotRemoveAReplacementMovie() async throws {
        let (requests, requestSent) = AsyncStream<Void>.makeStream()
        let (results, response) = AsyncStream<MotionArtworkRevalidation>.makeStream()
        defer { requestSent.finish(); response.finish() }
        let (cache, root) = try makeCache(revalidationInterval: 0) { _, _, _ in
            requestSent.yield()
            var iterator = results.makeAsyncIterator()
            return await iterator.next() ?? .unavailable
        }
        defer { try? FileManager.default.removeItem(at: root) }
        let source = URL(string: "https://mvod.itunes.apple.com/artwork/race.mp4")!
        let staging = await cache.stage(source: source, aspectRatio: 1)
        try Data(repeating: 0x41, count: 64).write(to: staging.url)
        let old = await cache.commit(staging,
                                     validators: MotionArtworkValidators(etag: "\"v1\"", lastModified: nil))
        _ = try #require(old)
        let lookup = Task { await cache.cachedURL(source: source, aspectRatio: 1, allowsCellular: false) }
        var requestsIterator = requests.makeAsyncIterator()
        await requestsIterator.next()
        let newMovie = try await stage(cache, source: source, bytes: 128)
        response.yield(.changed(MotionArtworkValidators(etag: "\"v2\"", lastModified: nil)))
        #expect(await lookup.value == newMovie)
        #expect(try Data(contentsOf: newMovie).count == 128)
    }
    @Test func notModifiedRevalidationKeepsTheAssembledMovie() async throws {
        let calls = Mutex(0)
        let validators = MotionArtworkValidators(etag: "\"v1\"", lastModified: nil)
        let (cache, root) = try makeCache(revalidationInterval: 0) { _, _, _ in
            calls.withLock { $0 += 1 }
            return .notModified
        }
        defer { try? FileManager.default.removeItem(at: root) }
        let source = URL(string: "https://mvod.itunes.apple.com/artwork/revalidate.m3u8")!
        let staging = await cache.stage(source: source, aspectRatio: 1)
        try Data(repeating: 0x41, count: 64).write(to: staging.url)
        let committed = try #require(await cache.commit(
            staging, validators: validators
        ))
        #expect(await cache.cachedURL(source: source, aspectRatio: 1, allowsCellular: false) == committed)
        #expect(calls.withLock { $0 } == 1)
    }

    @Test func concurrentStaleReadsShareOneConditionalRequest() async throws {
        let calls = Mutex(0)
        let (cache, root) = try makeCache(revalidationInterval: 0.1) { _, _, _ in
            calls.withLock { $0 += 1 }
            try? await Task.sleep(for: .milliseconds(100))
            return .notModified
        }
        defer { try? FileManager.default.removeItem(at: root) }
        let source = URL(string: "https://mvod.itunes.apple.com/artwork/shared.m3u8")!
        let staging = await cache.stage(source: source, aspectRatio: 1)
        try Data(repeating: 0x41, count: 64).write(to: staging.url)
        let movie = try #require(await cache.commit(staging,
            validators: MotionArtworkValidators(etag: "\"v1\"", lastModified: nil)))
        try await Task.sleep(for: .milliseconds(120))
        await withTaskGroup(of: URL?.self) { group in
            for _ in 0..<32 {
                group.addTask { await cache.cachedURL(source: source, aspectRatio: 1, allowsCellular: false) }
            }
            for await result in group { #expect(result == movie) }
        }
        #expect(calls.withLock { $0 } == 1)
    }

    @Test func changedValidatorDropsTheAssembledMovie() async throws {
        let validators = MotionArtworkValidators(etag: "\"v1\"", lastModified: nil)
        let (cache, root) = try makeCache(revalidationInterval: 0) { _, _, _ in
            .changed(MotionArtworkValidators(etag: "\"v2\"", lastModified: nil))
        }
        defer { try? FileManager.default.removeItem(at: root) }
        let source = URL(string: "https://mvod.itunes.apple.com/artwork/changed.m3u8")!
        let staging = await cache.stage(source: source, aspectRatio: 1)
        try Data(repeating: 0x41, count: 64).write(to: staging.url)
        let committed = try #require(await cache.commit(
            staging, validators: validators
        ))
        #expect(await cache.cachedURL(source: source, aspectRatio: 1, allowsCellular: false) == nil)
        #expect(!FileManager.default.fileExists(atPath: committed.path))
    }

    @Test func recentlyUsedMovieSurvivesBudgetEviction() async throws {
        let (cache, root) = try makeCache(maxBytes: 150, activeGrace: 60)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = URL(string: "https://mvod.itunes.apple.com/artwork/active.m3u8")!
        let second = URL(string: "https://mvod.itunes.apple.com/artwork/second.m3u8")!
        let firstURL = try await stage(cache, source: first, bytes: 100)
        #expect(await cache.cachedURL(source: first, aspectRatio: 1, allowsCellular: false) == firstURL)
        let newReservation = await cache.stage(source: second, aspectRatio: 1)
        try Data(repeating: 0x41, count: 100).write(to: newReservation.url)
        #expect(await cache.commit(newReservation) == nil)
        #expect(FileManager.default.fileExists(atPath: firstURL.path))
        #expect(!FileManager.default.fileExists(atPath: newReservation.url.path))
        #expect(await cache.cachedURL(source: second, aspectRatio: 1, allowsCellular: false) == nil)
    }

    @Test func failedWiFiValidationDoesNotSuppressCellularValidation() async throws {
        let policies = Mutex([Bool]())
        let (cache, root) = try makeCache(revalidationInterval: 0.15) { _, _, allowsCellular in
            policies.withLock { $0.append(allowsCellular) }
            return allowsCellular ? .changed(nil) : .unavailable
        }
        defer { try? FileManager.default.removeItem(at: root) }
        let source = URL(string: "https://mvod.itunes.apple.com/artwork/policy.mp4")!
        let staging = await cache.stage(source: source, aspectRatio: 1)
        try Data(repeating: 0x41, count: 64).write(to: staging.url)
        let movie = try #require(await cache.commit(staging, validators: .init(etag: nil, lastModified: "old")))
        try await Task.sleep(for: .milliseconds(180))
        #expect(await cache.cachedURL(source: source, aspectRatio: 1, allowsCellular: false) == movie)
        #expect(await cache.cachedURL(source: source, aspectRatio: 1, allowsCellular: false) == movie)
        #expect(await cache.cachedURL(source: source, aspectRatio: 1, allowsCellular: true) == nil)
        #expect(policies.withLock { $0 } == [false, true])
    }

    @Test func manifestNeverStoresTheSourceQuery() async throws {
        let (cache, root) = try makeCache()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = URL(string: "https://mvod.itunes.apple.com/artwork/token.m3u8?token=SECRET-QUERY")!
        _ = try await stage(cache, source: source, bytes: 64)
        let manifest = try String(contentsOf: root.appendingPathComponent("manifest.json"), encoding: .utf8)
        #expect(!manifest.contains("SECRET-QUERY"))
        #expect(!manifest.contains("token="))
    }

}
