// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import CryptoKit
import OSLog
import UIKit

// MARK: - Fetcher protocol (testability seam)

/// Downloads raw image bytes; tests substitute their own implementation.
nonisolated protocol ExternalArtworkFetcher: Sendable {
    func fetchData(from url: URL) async throws -> Data
}

/// Production fetcher: a dedicated URLSession following the artwork network policy, with
/// short timeouts and at most two parallel connections per host.
nonisolated struct URLSessionExternalFetcher: ExternalArtworkFetcher {
    private let session: URLSession

    nonisolated init() {
        let configuration = URLSessionConfiguration.default
        ArtworkNetworkPolicy.configure(configuration)
        configuration.httpMaximumConnectionsPerHost = 2
        configuration.timeoutIntervalForResource = 30
        configuration.timeoutIntervalForRequest = 15
        session = URLSession(configuration: configuration)
    }

    func fetchData(from url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        ArtworkNetworkPolicy.apply(to: &request)
        let (payload, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode
        guard let status, (200..<300).contains(status) else {
            throw URLError(.badServerResponse)
        }
        return payload
    }
}

// MARK: - Cache actor

/// Two-level cache for cover art that does not come from the user's server, such as the
/// Cover Art Archive. Lookups try an in-memory LRU, then files under
/// Caches/app.luma/external-covers/, then the network. Files older than the TTL (90 days by
/// default) are ignored, and garbage collection also keeps the folder under a byte budget.
actor ExternalArtworkCache {
    static let appleCatalog = ExternalArtworkCache(
        cacheDirectory: URL.cachesDirectory.appendingPathComponent("app.luma/apple-music-catalog-covers", isDirectory: true),
        maxSizeBytes: 30 * 1024 * 1024,
        maxMemoryEntries: 12,
        maxMemoryBytes: 8 * 1024 * 1024
    )

    // MARK: - Configuration

    private let entryLifetime: TimeInterval
    private let diskBudget: Int64
    private let folder: URL
    private let downloader: any ExternalArtworkFetcher
    /// Limits how many disk reads and image decodes run at the same time.
    private let decodePermits = CoverDecodeGate(limit: 2)

    // MARK: - State

    private var recentImages: CostBoundedCache<URL, PlatformImage>
    /// One shared load per URL, so simultaneous requests fetch and decode only once.
    private var pendingLoads: [URL: Task<PlatformImage?, Never>] = [:]
    /// Bumped whenever memory is purged; loads started before a purge are not memoised.
    private var purgeCount = 0
    private var isResetting = false

    // MARK: - Init

    init(
        cacheDirectory: URL? = nil,
        fetcher: (any ExternalArtworkFetcher)? = nil,
        ttl: TimeInterval = 90 * 24 * 3600,
        maxSizeBytes: Int64 = 100 * 1024 * 1024,
        maxMemoryEntries: Int = 30,
        maxMemoryBytes: Int = 24 * 1024 * 1024
    ) {
        let fileManager = FileManager.default
        let location = cacheDirectory ?? fileManager
            .urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("app.luma/external-covers", isDirectory: true)
        try? fileManager.createDirectory(at: location, withIntermediateDirectories: true)

        folder = location
        downloader = fetcher ?? URLSessionExternalFetcher()
        entryLifetime = ttl
        diskBudget = maxSizeBytes
        recentImages = CostBoundedCache(countLimit: maxMemoryEntries, costLimit: maxMemoryBytes)
    }

    // MARK: - Public API

    func image(for url: URL, allowNetwork: Bool = true) async -> PlatformImage? {
        if isResetting { return nil }

        if let remembered = recentImages.value(forKey: url) {
            let fileName = url.lastPathComponent
            Logger.externalArtwork.debug("ExternalArtworkCache: memory hit \(fileName, privacy: .public)")
            return remembered
        }
        if let sharedLoad = pendingLoads[url] {
            return await sharedLoad.value
        }

        let purgesAtStart = purgeCount
        let cacheFile = diskURL(for: url)
        // Disk access, decoding and writes run detached, away from both this actor and the UI.
        let load = Task.detached(priority: .utility) { [downloader, entryLifetime, decodePermits] in
            await Self.resolve(
                url,
                fileURL: cacheFile,
                allowNetwork: allowNetwork,
                ttl: entryLifetime,
                fetcher: downloader,
                gate: decodePermits
            )
        }
        pendingLoads[url] = load
        let resolved = await load.value
        pendingLoads[url] = nil

        guard let resolved else { return nil }
        if purgesAtStart == purgeCount {
            recentImages.insert(resolved, forKey: url, cost: resolved.decodedMemoryCost)
        }
        return resolved
    }

    func clearMemoryCache() {
        purgeCount &+= 1
        recentImages.removeAll()
    }

    /// Empties both the memory cache and the files on disk, e.g. from a Settings reset.
    func clearAll() async {
        if isResetting { return }
        isResetting = true
        defer { isResetting = false }

        clearMemoryCache()

        // Cancel pending loads and wait for them to finish before deleting anything, so that
        // none of them can write its file back after the folder has been emptied.
        let outstanding = Array(pendingLoads.values)
        for load in outstanding {
            load.cancel()
        }
        for load in outstanding {
            _ = await load.value
        }

        let fileManager = FileManager.default
        let entries = try? fileManager.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: nil,
            options: .skipsHiddenFiles
        )
        guard let entries else { return }
        for entry in entries {
            try? fileManager.removeItem(at: entry)
        }
        Logger.externalArtwork.info("ExternalArtworkCache: cleared all entries")
    }

    // MARK: - Garbage collection

    /// Deletes files whose modification date is older than the TTL, then, if the rest still
    /// exceeds the byte budget, deletes the oldest remaining files until it no longer does.
    func runGarbageCollection() {
        let fileManager = FileManager.default
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        guard let files = try? fileManager.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: Array(keys),
            options: .skipsHiddenFiles
        ) else { return }

        // Pass 1: age limit.
        let cutoff = Date(timeIntervalSinceNow: -entryLifetime)
        var kept: [(url: URL, modified: Date, bytes: Int64)] = []
        var expiredFiles = 0
        for file in files {
            let metadata = try? file.resourceValues(forKeys: keys)
            let modified = metadata?.contentModificationDate ?? .distantPast
            guard modified >= cutoff else {
                try? fileManager.removeItem(at: file)
                expiredFiles += 1
                continue
            }
            kept.append((url: file, modified: modified, bytes: Int64(metadata?.fileSize ?? 0)))
        }

        // Pass 2: byte budget, oldest files first.
        var remainingBytes = kept.reduce(0) { $0 + $1.bytes }
        var trimmedFiles = 0
        for entry in kept.sorted(by: { $0.modified < $1.modified }) where remainingBytes > diskBudget {
            try? fileManager.removeItem(at: entry.url)
            remainingBytes -= entry.bytes
            trimmedFiles += 1
        }

        Logger.externalArtwork.info("ExternalArtworkCache: GC done — \(expiredFiles) expired, \(trimmedFiles) over cap")
    }

    // MARK: - Private helpers

    /// Cache file for a remote URL: the SHA-256 of its absolute string with a `.jpg` suffix.
    private func diskURL(for url: URL) -> URL {
        folder.appendingPathComponent(Self.hexDigest(of: url.absoluteString) + ".jpg")
    }

    /// Disk first, then (when allowed) the network. Runs outside the actor.
    nonisolated private static func resolve(
        _ url: URL,
        fileURL: URL,
        allowNetwork: Bool,
        ttl: TimeInterval,
        fetcher: any ExternalArtworkFetcher,
        gate: CoverDecodeGate
    ) async -> PlatformImage? {
        let stored = await readStoredCopy(at: fileURL, ttl: ttl, gate: gate)
        if Task.isCancelled { return nil }
        if let stored { return stored }
        guard allowNetwork, mayDownload(url) else { return nil }
        return await download(url, into: fileURL, fetcher: fetcher, gate: gate)
    }

    /// Apple catalog images are only downloaded while that source is switched on.
    nonisolated private static func mayDownload(_ url: URL) -> Bool {
        !AppleArtworkURLBuilder.isImageURL(url) || AppleArtworkNetworkAccess.isEnabled
    }

    /// Reads and decodes the cached file while holding a decode permit. The gate only refuses
    /// a permit to a cancelled task, and the caller checks for cancellation right afterwards.
    nonisolated private static func readStoredCopy(at fileURL: URL, ttl: TimeInterval, gate: CoverDecodeGate) async -> PlatformImage? {
        guard await gate.acquire() else { return nil }
        let image = Task.isCancelled ? nil : diskImage(at: fileURL, maxAge: ttl)
        await gate.release()
        return image
    }

    /// Fetches, decodes and, only when decoding worked, stores the bytes on disk.
    nonisolated private static func download(
        _ url: URL,
        into fileURL: URL,
        fetcher: any ExternalArtworkFetcher,
        gate: CoverDecodeGate
    ) async -> PlatformImage? {
        do {
            let payload = try await fetcher.fetchData(from: url)
            guard await gate.acquire() else { return nil }
            let image = Task.isCancelled ? nil : decode(payload)
            await gate.release()
            guard let image, !Task.isCancelled else { return nil }

            let fileManager = FileManager.default
            try? fileManager.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? payload.write(to: fileURL, options: .atomic)
            return image
        } catch {
            let reason = error.logSummary
            Logger.externalArtwork.debug("ExternalArtworkCache: fetch failed for \(url, privacy: .private): \(reason, privacy: .public)")
            return nil
        }
    }

    nonisolated private static func diskImage(at file: URL, maxAge: TimeInterval) -> PlatformImage? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              let modified = attributes[.modificationDate] as? Date,
              Date().timeIntervalSince(modified) < maxAge,
              let bytes = try? Data(contentsOf: file)
        else { return nil }
        return decode(bytes)
    }

    nonisolated private static func decode(_ data: Data) -> PlatformImage? {
        ArtworkImageCache.thumbnailImage(from: data, maxDimension: ArtworkTier.hero.decodePixels)
    }

    /// Lower-case hexadecimal SHA-256 of the UTF-8 bytes of `text`.
    nonisolated private static func hexDigest(of text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).reduce(into: "") { hex, byte in
            if byte < 0x10 { hex += "0" }
            hex += String(byte, radix: 16)
        }
    }
}
