// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import MediaPlayer
import OSLog
import UIKit

/// Loads and caches artwork images for MPNowPlayingInfoCenter.
/// Isolated actor so concurrent artwork fetches don't race on the cache dictionary.
actor ArtworkLoader {
    /// Request identity includes the URL and credentials for both caching and coalescing.
    /// A fetch that failed without credentials must not suppress a later
    /// authenticated retry for the same URL (Cloudflare-protected hosts answer
    /// 403 until the cover header is attached).
    private struct RequestKey: Hashable {
        let url: URL
        let credentials: Int
    }

    private var cache = CostBoundedCache<RequestKey, MPMediaItemArtwork>(
        countLimit: 8, costLimit: 24 * 1024 * 1024
    )
    private var inFlight: [RequestKey: Task<PlatformImage?, Never>] = [:]
    private var failedLoadUntil = CostBoundedCache<RequestKey, Date>(countLimit: 128, costLimit: 128)
    private var cacheGeneration = 0
    private let session: URLSession
    private static let networkFailureCooldown: TimeInterval = 60

    init(session: URLSession? = nil) {
        let config = URLSessionConfiguration.default
        ArtworkNetworkPolicy.configure(config)
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 30
        config.httpMaximumConnectionsPerHost = 2
        self.session = session ?? URLSession(configuration: config)
    }

    /// Returns cached artwork if available, otherwise fetches from `url` injecting
    /// `headers` into the request (required for Cloudflare-protected hosts).
    func artwork(for url: URL, headers: [String: String]) async -> MPMediaItemArtwork? {
        let key = RequestKey(url: url, credentials: Self.credentialSignature(headers))
        if let cached = cache.value(forKey: key) { return cached }
        if let task = inFlight[key] {
            let generation = cacheGeneration
            guard let image = await task.value, generation == cacheGeneration else { return nil }
            return cachedArtwork(for: key, image: image)
        }
        if shouldSkipNetworkFetch(key) { return nil }

        // This loader serves only Now Playing, not library prefetching.
        let generation = cacheGeneration
        var request = URLRequest(url: url)
        ArtworkNetworkPolicy.apply(to: &request)
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }

        let task = Task.detached(priority: .utility) { [session, request] () -> PlatformImage? in
            do {
                let data: Data
                if url.isFileURL {
                    data = try Data(contentsOf: url)
                } else {
                    let (bytes, response) = try await session.data(for: request)
                    guard let http = response as? HTTPURLResponse,
                          (200..<300).contains(http.statusCode) else { return nil }
                    data = bytes
                }
                guard !Task.isCancelled else { return nil }
                return ArtworkImageCache.thumbnailImage(from: data, maxDimension: ArtworkTier.hero.decodePixels)
            } catch {
                Logger.artworkCache.debug("ArtworkLoader: artwork load failed: \(error.logSummary, privacy: .public)")
                return nil
            }
        }
        inFlight[key] = task
        let result = await task.value
        guard generation == cacheGeneration else { return nil }
        inFlight[key] = nil
        guard let image = result else {
            if !url.isFileURL { rememberNetworkFailure(key) }
            return nil
        }
        failedLoadUntil.removeValue(forKey: key)
        return cachedArtwork(for: key, image: image)
    }

    private func cachedArtwork(for key: RequestKey, image: PlatformImage) -> MPMediaItemArtwork {
        if let artwork = cache.value(forKey: key) { return artwork }
        let artwork = Self.makeArtwork(image)
        cache.insert(artwork, forKey: key, cost: image.decodedMemoryCost)
        return artwork
    }

    func clearCache() {
        cacheGeneration &+= 1
        for task in inFlight.values { task.cancel() }
        inFlight.removeAll()
        cache.removeAll()
        failedLoadUntil.removeAll()
    }

    private func shouldSkipNetworkFetch(_ key: RequestKey) -> Bool {
        guard !key.url.isFileURL, let retryDate = failedLoadUntil.value(forKey: key) else { return false }
        if retryDate > Date() { return true }
        failedLoadUntil.removeValue(forKey: key)
        return false
    }

    private func rememberNetworkFailure(_ key: RequestKey) {
        failedLoadUntil.insert(Date().addingTimeInterval(Self.networkFailureCooldown), forKey: key, cost: 1)
    }

    /// Order-independent, non-reversible signature of a header set. Used only as an
    /// in-memory dictionary key — never logged or persisted.
    nonisolated static func credentialSignature(_ headers: [String: String]) -> Int {
        var hasher = Hasher()
        for key in headers.keys.sorted() {
            hasher.combine(key)
            hasher.combine(headers[key])
        }
        return hasher.finalize()
    }

    nonisolated static func makeArtwork(_ image: PlatformImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { requestedSize in
            guard requestedSize.width.isFinite, requestedSize.height.isFinite,
                  requestedSize.width > 0, requestedSize.height > 0,
                  image.size.width > 0, image.size.height > 0 else { return image }
            let scale = min(1, requestedSize.width / image.size.width, requestedSize.height / image.size.height)
            return image.resized(maxDimension: max(1, max(image.size.width, image.size.height) * scale))
        }
    }
}
