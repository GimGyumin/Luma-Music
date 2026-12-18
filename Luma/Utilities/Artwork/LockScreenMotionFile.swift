// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// Keeps the local movie alive for the life of its artwork consumer.
actor LockScreenMotionFile {
    let source: URL
    let aspectRatio: Double?
    let allowsCellular: Bool
    /// Shared persistent path once known. The disk cache owns the file; this handle must not
    /// delete it when a view goes away.
    private var destination: URL?
    private var pending: (id: UUID, work: Task<URL?, Never>)?
    private var callers: Set<UUID> = []
    private var ready = false
    private var invalidated = false

    init(source: URL, aspectRatio: Double?, allowsCellular: Bool = false) {
        self.source = source
        self.aspectRatio = aspectRatio
        self.allowsCellular = allowsCellular
    }

    deinit {
        pending?.work.cancel()
    }

    func cancelPendingDownload() {
        pending?.work.cancel()
    }

    func discard() {
        invalidated = true
        pending?.work.cancel()
    }

    func fileURL() async -> URL? {
        guard !invalidated, !Task.isCancelled else { return nil }
        if ready, let destination, FileManager.default.fileExists(atPath: destination.path) {
            return destination
        }
        let cached = await MotionArtworkDiskCache.shared.cachedURL(
            source: source, aspectRatio: aspectRatio, allowsCellular: allowsCellular
        )
        guard !invalidated, !Task.isCancelled else { return nil }
        if let cached {
            destination = cached
            ready = true
            return cached
        }
        let caller = UUID()
        callers.insert(caller)
        defer { callers.remove(caller) }
        return await withTaskCancellationHandler {
            let result = await download()
            return Task.isCancelled ? nil : result
        } onCancel: {
            Task { await self.cancel(caller) }
        }
    }

    private func cancel(_ caller: UUID) {
        callers.remove(caller)
        if callers.isEmpty { pending?.work.cancel() }
    }

    private func download() async -> URL? {
        if let pending {
            let result = await pending.work.value
            return invalidated ? nil : result
        }
        let id = UUID()
        let work: Task<URL?, Never> = Task { [source, aspectRatio, allowsCellular] in
            let cache = MotionArtworkDiskCache.shared
            let staging = await cache.stage(source: source, aspectRatio: aspectRatio)
            do {
                let validators = try await MotionArtworkFileLoader.fetch(
                    source, aspectRatio: aspectRatio, allowsCellular: allowsCellular, to: staging.url)
                return await cache.commit(staging, validators: validators)
            } catch {
                try? FileManager.default.removeItem(at: staging.url)
                return nil
            }
        }
        pending = (id, work)
        let result = await work.value
        if pending?.id == id {
            pending = nil
            ready = result != nil
            destination = result
        }
        if invalidated { return nil }
        return result
    }

    nonisolated static func singleMovie(in playlist: String, relativeTo base: URL) -> URL? {
        MotionArtworkPlaylist.media(playlist, relativeTo: base)?.singleMovie
    }
}

/// Recent motion files can be reused across pages without retaining a decoder or player.
actor MotionArtworkFileCache {
    static let shared = MotionArtworkFileCache()

    private struct Key: Hashable {
        let url: URL
        let ratio: Double?
        let allowsCellular: Bool
    }
    private var files = CostBoundedCache<Key, LockScreenMotionFile>(countLimit: 4, costLimit: 4)

    func file(for source: URL, aspectRatio: Double?, allowsCellular: Bool) -> LockScreenMotionFile {
        let key = Key(url: source, ratio: aspectRatio, allowsCellular: allowsCellular)
        if let file = files.value(forKey: key) { return file }
        let file = LockScreenMotionFile(source: source, aspectRatio: aspectRatio, allowsCellular: allowsCellular)
        files.insert(file, forKey: key, cost: 1)
        return file
    }

    func clear() async {
        let entries = files.values
        files.removeAll()
        for entry in entries { await entry.discard() }
    }
}
