// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import CryptoKit
import Foundation

nonisolated struct MotionArtworkValidators: Codable, Equatable, Sendable {
    let etag: String?
    let lastModified: String?

    var isEmpty: Bool { etag == nil && lastModified == nil }
}

nonisolated enum MotionArtworkRevalidation: Equatable, Sendable {
    case notModified
    case changed(MotionArtworkValidators?)
    case unavailable
}

typealias MotionArtworkRevalidator = @Sendable (URL, MotionArtworkValidators, Bool) async
    -> MotionArtworkRevalidation

/// Persistent, bounded cache for Apple motion artwork.
///
/// Motion artwork is a multi-megabyte movie. It used to live only in `tmp`, so every app launch
/// or cover revisit downloaded the same unchanged loop again. This cache keeps the assembled
/// movie in `Caches` (system-purgeable) and serves it without a body download while it is
/// younger than `maximumAge`.
///
/// A cached movie is conditionally revalidated with the **master playlist / movie URL** after
/// `revalidationInterval`: ETag and Last-Modified are sent as `If-None-Match` /
/// `If-Modified-Since`, and only a 304 (or an unchanged validator pair) keeps the assembled
/// file. If the server offers no validators, the TTL remains the fallback. The manifest stores
/// only a redacted host, never the source URL's path/query, so signed query tokens cannot leak
/// into Application Support/Caches metadata.
actor MotionArtworkDiskCache {
    static let shared = MotionArtworkDiskCache()

    private struct Entry: Codable {
        let key: String
        /// Host only. The key is a SHA-256 of the full source URL, which is not persisted.
        let host: String?
        let aspectRatio: Double?
        let fileName: String
        let byteCount: Int
        let storedAt: Date
        // Optional so existing manifests can still be decoded.
        let revision: UUID?
        let etag: String?
        let lastModified: String?
        var lastValidatedAt: Date?
        var lastUsedAt: Date?
        var lastUnavailableWithoutCellular: Date? = nil
        var lastUnavailableWithCellular: Date? = nil

        var validators: MotionArtworkValidators? {
            let value = MotionArtworkValidators(etag: etag, lastModified: lastModified)
            return value.isEmpty ? nil : value
        }
    }

    private let directory: URL
    private let manifestURL: URL
    private let maximumBytes: Int
    private let maximumAge: TimeInterval
    private let revalidationInterval: TimeInterval
    private let activeGrace: TimeInterval
    private let revalidator: MotionArtworkRevalidator
    private var entries: [String: Entry] = [:]
    private struct RevalidationKey: Hashable, Sendable {
        let entryKey: String
        let revision: UUID?
        let allowsCellular: Bool
    }
    private var revalidations: [RevalidationKey: Task<Void, Never>] = [:]
    private var loaded = false
    private var generation = UUID()

    init(
        directory: URL? = nil,
        maximumBytes: Int = 128 * 1024 * 1024,
        maximumAge: TimeInterval = 7 * 24 * 60 * 60,
        revalidationInterval: TimeInterval = 6 * 60 * 60,
        activeGrace: TimeInterval = 60 * 60,
        revalidator: @escaping MotionArtworkRevalidator = MotionArtworkFileLoader.revalidate
    ) {
        let root = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LumaMotionArtwork", isDirectory: true)
        self.directory = root
        self.manifestURL = root.appendingPathComponent("manifest.json")
        self.maximumBytes = max(1, maximumBytes)
        self.maximumAge = max(0, maximumAge)
        self.revalidationInterval = max(0, revalidationInterval)
        self.activeGrace = max(0, activeGrace)
        self.revalidator = revalidator
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    /// Existing movie. Revalidates only after `revalidationInterval` when the entry has
    /// validators; a changed source returns nil so the caller downloads a fresh presentation.
    func cachedURL(source: URL, aspectRatio: Double?, allowsCellular: Bool) async -> URL? {
        hydrate()
        let key = Self.key(source: source, aspectRatio: aspectRatio)
        guard var entry = entries[key] else { return nil }
        let url = directory.appendingPathComponent(entry.fileName)
        guard FileManager.default.fileExists(atPath: url.path) else {
            entries[key] = nil
            persistManifest()
            return nil
        }
        let now = Date()
        if maximumAge > 0, now.timeIntervalSince(entry.storedAt) > maximumAge {
            entries[key] = nil
            try? FileManager.default.removeItem(at: url)
            persistManifest()
            return nil
        }
        entry.lastUsedAt = now
        entries[key] = entry

        guard let validators = entry.validators,
              let lastValidatedAt = entry.lastValidatedAt,
              now.timeIntervalSince(lastValidatedAt) >= revalidationInterval else {
            return url
        }
        let lastUnavailable = allowsCellular ? entry.lastUnavailableWithCellular : entry.lastUnavailableWithoutCellular
        if let lastUnavailable, now.timeIntervalSince(lastUnavailable) < revalidationInterval { return url }
        let request = RevalidationKey(entryKey: key, revision: entry.revision, allowsCellular: allowsCellular)
        let work: Task<Void, Never>
        if let pending = revalidations[request] {
            work = pending
        } else {
            let revalidator = self.revalidator
            let validatedAt = entry.lastValidatedAt
            work = Task { [weak self] in
                let result = await revalidator(source, validators, allowsCellular)
                guard !Task.isCancelled else { return }
                await self?.finishRevalidation(request, result: result, previousValidation: validatedAt)
            }
            revalidations[request] = work
        }
        await work.value
        guard !Task.isCancelled, entries[key] != nil,
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    private func finishRevalidation(_ request: RevalidationKey, result: MotionArtworkRevalidation,
                                    previousValidation: Date?) {
        revalidations[request] = nil
        guard var latest = entries[request.entryKey], latest.revision == request.revision else { return }
        switch result {
        case .notModified:
            guard latest.lastValidatedAt == previousValidation else { return }
            latest.lastValidatedAt = Date()
            latest.lastUnavailableWithoutCellular = nil
            latest.lastUnavailableWithCellular = nil
            entries[request.entryKey] = latest
        case .unavailable:
            // Back off only the failed network policy. Another policy may still reach the server.
            guard latest.lastValidatedAt == previousValidation else { return }
            if request.allowsCellular { latest.lastUnavailableWithCellular = Date() }
            else { latest.lastUnavailableWithoutCellular = Date() }
            entries[request.entryKey] = latest
        case .changed:
            entries[request.entryKey] = nil
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(latest.fileName))
        }
        persistManifest()
    }

    struct Staging: Sendable {
        let url: URL
        fileprivate let generation: UUID
        fileprivate let previousRevision: UUID?
        fileprivate let previousStoredAt: Date?
        fileprivate let key: String
        fileprivate let host: String?
        fileprivate let aspectRatio: Double?
    }

    /// The reservation becomes stale if the cache is cleared while the download is in flight.
    func stage(source: URL, aspectRatio: Double?) -> Staging {
        hydrate()
        let key = Self.key(source: source, aspectRatio: aspectRatio)
        let url = directory.appendingPathComponent("\(key.prefix(16))-\(UUID().uuidString).mp4")
        let previous = entries[key]
        return Staging(url: url, generation: generation, previousRevision: previous?.revision,
                       previousStoredAt: previous?.storedAt, key: key, host: source.host, aspectRatio: aspectRatio)
    }

    /// Atomically install a completed movie, bound the store, and return its final URL.
    @discardableResult
    func commit(
        _ staging: Staging,
        validators: MotionArtworkValidators? = nil
    ) -> URL? {
        hydrate()
        let key = staging.key
        let fileName = "\(key).mp4"
        let destination = directory.appendingPathComponent(fileName)
        let now = Date()
        let size: Int
        let evictions: [Entry]
        do {
            try Task.checkCancellation()
            guard staging.generation == generation else { throw CancellationError() }
            // Two consumers can download the same URL under different network policies.
            // Once one has installed a new revision, a late response must not roll it back.
            let current = entries[key]
            if current?.revision != staging.previousRevision || current?.storedAt != staging.previousStoredAt {
                try? FileManager.default.removeItem(at: staging.url)
                guard current != nil, FileManager.default.fileExists(atPath: destination.path) else { return nil }
                return destination
            }
            size = try staging.url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size > 0 else { throw CocoaError(.fileReadCorruptFile) }
            guard let plan = evictionPlan(bytes: size, replacing: key, now: now) else {
                throw CocoaError(.fileWriteOutOfSpace)
            }
            evictions = plan
            try StagedFileWrite.commit(staging.url, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: staging.url)
            return nil
        }
        for victim in evictions {
            entries[victim.key] = nil
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(victim.fileName))
        }
        entries[key] = Entry(
            key: key,
            host: staging.host,
            aspectRatio: staging.aspectRatio,
            fileName: fileName,
            byteCount: size,
            storedAt: now,
            revision: UUID(),
            etag: validators?.etag,
            lastModified: validators?.lastModified,
            lastValidatedAt: validators == nil ? nil : now,
            lastUsedAt: now
        )
        prune(now: now)
        persistManifest()
        return destination
    }

    func removeAll() {
        hydrate()
        generation = UUID()
        for work in revalidations.values { work.cancel() }
        revalidations.removeAll()
        for entry in entries.values {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(entry.fileName))
        }
        entries.removeAll()
        loaded = true
        try? FileManager.default.removeItem(at: manifestURL)
    }

    private func evictionPlan(bytes: Int, replacing key: String, now: Date) -> [Entry]? {
        guard bytes <= maximumBytes else { return nil }
        let remaining = entries.values.filter { $0.key != key }
        var needed = remaining.reduce(bytes) { $0 + $1.byteCount } - maximumBytes
        var victims: [Entry] = []
        guard needed > 0 else { return victims }
        for entry in remaining.sorted(by: { $0.storedAt < $1.storedAt }) {
            if let used = entry.lastUsedAt, now.timeIntervalSince(used) < activeGrace { continue }
            victims.append(entry)
            needed -= entry.byteCount
            if needed <= 0 { return victims }
        }
        return nil
    }

    private func prune(now: Date = Date()) {
        if maximumAge > 0 {
            let expired = entries.values
                .filter { now.timeIntervalSince($0.storedAt) > maximumAge }
                .map(\.key)
            for key in expired {
                guard let entry = entries.removeValue(forKey: key) else { continue }
                try? FileManager.default.removeItem(at: directory.appendingPathComponent(entry.fileName))
            }
        }
        var total = entries.values.reduce(0) { $0 + max(0, $1.byteCount) }
        guard total > maximumBytes else { return }
        let ordered = entries.values.sorted { $0.storedAt < $1.storedAt }
        for entry in ordered {
            guard total > maximumBytes else { break }
            // A file served recently may be owned by a live AVPlayer. Evicting it can turn a
            // playing loop into a failed decode; skip it until the grace window expires.
            if let used = entry.lastUsedAt, now.timeIntervalSince(used) < activeGrace { continue }
            entries[entry.key] = nil
            total -= max(0, entry.byteCount)
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(entry.fileName))
        }
    }

    private func hydrate() {
        guard !loaded else { return }
        loaded = true
        guard let data = try? Data(contentsOf: manifestURL),
              let decoded = try? JSONDecoder().decode([String: Entry].self, from: data) else { return }
        entries = decoded
        prune()
        // Rewrite immediately: an older manifest may still contain a full source URL
        // (`source`) that this version never persists. The rewrite drops it.
        persistManifest()
    }

    /// The manifest is tiny (one entry per movie) and this actor is off the main actor.
    /// Writing synchronously here removes the out-of-order writer race entirely.
    private func persistManifest() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: manifestURL, options: [.atomic])
    }

    private static func key(source: URL, aspectRatio: Double?) -> String {
        let ratio = aspectRatio.map { String(format: "%.4f", $0) } ?? "any"
        let digest = SHA256.hash(data: Data("\(source.absoluteString)|\(ratio)".utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
