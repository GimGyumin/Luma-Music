// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import CryptoKit
import SwiftData
import SwiftSonic
import OSLog
import Synchronization

extension DownloadService {
    nonisolated static func coverStorageName(for id: String, serverId: UUID) -> String {
        coverStorageName(for: id, serverId: serverId, sharesContent: true)
    }

    nonisolated static func legacyCoverStorageName(for id: String, serverId: UUID) -> String {
        coverStorageName(for: id, serverId: serverId, sharesContent: false)
    }

    nonisolated static func coverStorageName(for id: String, serverId: UUID, sharesContent: Bool) -> String {
        let parts = id.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false)
        let base = String(parts[0])
        let hash = SHA256.hash(data: Data((sharesContent ? ArtworkIdentity.key(base) : base).utf8)).map { String(format: "%02x", $0) }.joined()
        // Only known suffixes carry semantics; arbitrary remote IDs cannot become paths.
        let suffix = parts.count == 2 && ["thumb", "hero", "original-v1"].contains(String(parts[1])) ? "@" + parts[1] : ""
        let opaqueHash = suffix.isEmpty ? SHA256.hash(data: Data((sharesContent ? ArtworkIdentity.key(id) : id).utf8)).map { String(format: "%02x", $0) }.joined() : hash
        return serverId.uuidString + "--" + opaqueHash + suffix
    }

    func localCoverArtURL(forId coverArtId: String) async -> URL? {
        guard let sid = await MainActor.run(body: { serverService.state.activeServer?.id }) else { return nil }
        return await localCoverArtURL(forId: coverArtId, serverId: sid)
    }

    func localCoverArtURL(forId coverArtId: String, serverId: UUID) async -> URL? {
        let parts = coverArtId.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false)
        let baseID = String(parts[0])
        let suffix = parts.count == 2 ? "@" + parts[1] : ""
        let suffixes = suffix.isEmpty ? ["@original-v1", ""] : [suffix]
        for variant in suffixes {
            let url = artworkDirectory.appendingPathComponent(Self.coverStorageName(for: baseID + variant, serverId: serverId))
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        let candidates = await mediaIdentityService?.candidateRemoteIDsInBackground(
            for: baseID, serverId: serverId, entityType: .coverArt) ?? [baseID]
        guard !Task.isCancelled else { return nil }
        for candidate in candidates {
            for variant in suffixes {
                let url = artworkDirectory.appendingPathComponent(Self.coverStorageName(for: candidate + variant, serverId: serverId))
                if FileManager.default.fileExists(atPath: url.path) { return url }
                let previous = artworkDirectory.appendingPathComponent(Self.legacyCoverStorageName(for: candidate + variant, serverId: serverId))
                if previous != url, FileManager.default.fileExists(atPath: previous.path) {
                    do { try FileManager.default.moveItem(at: previous, to: url); return url } catch { return previous }
                }
                // Legacy global files have no reliable owner unless offline metadata proves
                // exactly one account references this ID. Keep ambiguous bytes, but don't display them.
                if !candidate.contains("/"), candidate != ".." {
                    let old = artworkDirectory.appendingPathComponent(candidate + variant)
                    if FileManager.default.fileExists(atPath: old.path), legacyCoverOwner(candidates) == serverId {
                        do { try FileManager.default.copyItem(at: old, to: url); return url } catch { }
                    }
                }
            }
        }
        return nil
    }

    private func legacyCoverOwner(_ candidates: [String]) -> UUID? {
        let context = ModelContext(modelContainer)
        func references(_ coverArtId: String?) -> Bool { coverArtId.map(candidates.contains) == true }
        let albumOwners = ((try? context.fetch(FetchDescriptor<DownloadedAlbum>())) ?? [])
            .filter { references($0.coverArtId) }.map(\.serverId)
        let playlistOwners = ((try? context.fetch(FetchDescriptor<DownloadedPlaylist>())) ?? [])
            .filter { references($0.coverArtId) }.map(\.serverId)
        let trackOwners = ((try? context.fetch(FetchDescriptor<DownloadedTrack>())) ?? [])
            .filter { references($0.coverArtId) }.map(\.serverId)
        // Only a single owning account makes a legacy global file safe to adopt.
        let owners = Set(albumOwners + playlistOwners + trackOwners)
        return owners.count == 1 ? owners.first : nil
    }

    func persistCover(_ data: Data, forId coverArtId: String) async {
        guard let sid = await MainActor.run(body: { serverService.state.isSigningOut ? nil : serverService.state.activeServer?.id }) else { return }
        await persistCover(data, forId: coverArtId, serverId: sid)
    }

    func persistCover(_ data: Data, forId coverArtId: String, serverId: UUID) async {
        guard let identity = try? await MainActor.run(body: { try serverService.state.requestIdentity(for: serverId) }) else { return }
        let name = Self.coverStorageName(for: coverArtId, serverId: serverId)
        guard await MainActor.run(body: { serverService.state.requestIsCurrent(identity) }), !Task.isCancelled else { return }
        do {
            try FileManager.default.createDirectory(at: artworkDirectory, withIntermediateDirectories: true)
            Self.excludeCoversFromBackup(artworkDirectory)
            try ArtworkContentStore.write(data, to: artworkDirectory.appendingPathComponent(name))
            Self.coverStoreRevision.add(1, ordering: .releasing)
        } catch { Logger.download.debug("Failed to persist scoped cover: \(error)") }
    }

    /// Covers can always be fetched again from the server. With bulk artwork on, the folder holds
    /// an original per album, which iCloud backup otherwise uploads (and re-uploads) in full.
    /// The flag on the folder covers files written later, including by background transfers.
    nonisolated static func excludeCoversFromBackup(_ directory: URL) {
        guard backupExcludedCoverDirectories.withLock({ $0.insert(directory).inserted }) else { return }
        var url = directory
        var resources = URLResourceValues()
        resources.isExcludedFromBackup = true
        do { try url.setResourceValues(resources) } catch {
            _ = backupExcludedCoverDirectories.withLock { $0.remove(directory) }
        }
    }

    func removeCover(forId coverArtId: String) async {
        guard let sid = await MainActor.run(body: { serverService.state.activeServer?.id }) else { return }
        await removeCover(forId: coverArtId, serverId: sid)
    }

    func removeCover(forId coverArtId: String, serverId: UUID) async {
        let url = artworkDirectory.appendingPathComponent(Self.coverStorageName(for: coverArtId, serverId: serverId))
        if FileManager.default.fileExists(atPath: url.path) { try? FileManager.default.removeItem(at: url) }
        Self.coverStoreRevision.add(1, ordering: .releasing)
    }

    @discardableResult
    func garbageCollectOrphanedCovers(referencedIds: Set<String>) async -> Int {
        let active = await MainActor.run { serverService.state.activeServer?.id }
        var retained = referencedIds
        if let active, let mediaIdentityService {
            retained = await mediaIdentityService.candidateRemoteIDsInBackground(
                for: referencedIds, serverId: active, entityType: .coverArt)
        }
        let accountClosed = await MainActor.run { serverService.state.isSigningOut || serverService.state.activeServer == nil }
        let clearAll = referencedIds.isEmpty && accountClosed
        let names = active.map { sid in Set(retained.flatMap { id in
            [Self.coverStorageName(for: id, serverId: sid),
             Self.coverStorageName(for: OriginalArtwork.storageID(id), serverId: sid)]
        }) } ?? []
        let entries = (try? FileManager.default.contentsOfDirectory(at: artworkDirectory, includingPropertiesForKeys: nil)) ?? []
        var count = 0
        for url in entries {
            let name = url.lastPathComponent
            // Ephemeral derivatives are independently evicted. A normal account cleanup
            // cannot remove another account's covers or ambiguously-owned legacy files.
            if !clearAll {
                guard let active, name.hasPrefix(active.uuidString + "--") else { continue }
                // Bulk/on-demand originals are referenced by the library, not just offline
                // audio/pins. A partial startup reference set cannot prove them orphaned.
                if name.hasSuffix("@original-v1") || name.hasSuffix("@thumb") || name.hasSuffix("@hero") { continue }
                if names.contains(name) { continue }
            }
            do { try FileManager.default.removeItem(at: url); count += 1 } catch { }
        }
        return count
    }

    /// Downloads original bytes to `artworkDirectory/<id>@original-v1`, independently of streaming caches.
    /// Throws on network or write error — callers must catch and treat as best-effort.
    func fetchOriginalCover(id: String, serverId: UUID) async throws {
        let normalizedID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedID.isEmpty else { return }
        let identity = try await MainActor.run { try serverService.state.requestIdentity(for: serverId) }
        let generation = downloadGeneration
        let storageID = Self.coverStorageName(for: OriginalArtwork.storageID(normalizedID), serverId: serverId)
        let originalURL = artworkDirectory.appendingPathComponent(storageID)
        if FileManager.default.fileExists(atPath: originalURL.path) {
            Logger.download.debug("Cover art '\(normalizedID, privacy: .public)' already on disk — skipping.")
            return
        }

        if let loader = originalArtworkLoader.withLock({ $0 }) {
            guard await loader(normalizedID, serverId),
                  await MainActor.run(body: { serverService.state.requestIsCurrent(identity) }) else {
                throw CancellationError()
            }
            try checkDownloadGeneration(generation)
            return
        }

        if let existing = inFlightCoverTasks[storageID] {
            try await existing.value
            return
        }

        let fetch = Task<Void, Error> {
            try await self.storeOriginalCover(id: normalizedID, destination: originalURL, identity: identity, generation: generation)
        }
        inFlightCoverTasks[storageID] = fetch
        defer { inFlightCoverTasks.removeValue(forKey: storageID) }
        try await awaitOwnedDownload(fetch)
    }

    private func storeOriginalCover(id: String, destination: URL, identity: ServerRequestIdentity, generation: UInt64) async throws {
        // Another completed request may have installed the file while this task waited to enter
        // the actor. Recheck immediately before performing network work.
        if FileManager.default.fileExists(atPath: destination.path) { return }

        let context = try await serverService.requestContext(serverID: identity.serverID)
        guard context.identity == identity else { throw CancellationError() }
        let credentials = context.credentials
        // Request the ORIGINAL (full-resolution) cover — no server-side `size` downscale —
        // so offline album art is stored at its highest quality.
        guard let artURL = context.client.coverArtURL(id: id, size: nil) else { throw LumaError.mediaNotFound(songId: id) }

        var coverRequest = URLRequest(url: artURL)
        ArtworkNetworkPolicy.apply(to: &coverRequest)
        for header in credentials.customHeaders {
            coverRequest.setValue(header.value, forHTTPHeaderField: header.key)
        }

        let (data, response) = try await coverSession.data(for: coverRequest)
        if Task.isCancelled { throw CancellationError() }
        guard Self.isSuccessfulHTTP(response) else {
            struct HTTPError: Error, Sendable {
                let statusCode: Int
            }
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw LumaError.downloadFailed(songId: id, underlying: HTTPError(statusCode: statusCode))
        }
        guard await Task.detached(priority: .utility, operation: {
            ArtworkImageCache.thumbnailImage(from: data, maxDimension: 8) != nil
        }).value else { throw URLError(.cannotDecodeContentData) }

        if Task.isCancelled { throw CancellationError() }
        try checkDownloadGeneration(generation)
        guard await MainActor.run(body: { serverService.state.requestIsCurrent(identity) }) else { throw CancellationError() }
        try checkDownloadGeneration(generation)
        // Persist the original bytes verbatim — no JPEG re-encode, no low-resolution decode.
        try FileManager.default.createDirectory(at: artworkDirectory, withIntermediateDirectories: true)
        try ArtworkContentStore.write(data, to: destination)
        await MainActor.run { NotificationCenter.default.post(name: OriginalArtwork.didInstall, object: id) }
        Logger.download.info("Cover art '\(id, privacy: .public)' downloaded (\(data.count) bytes, original)")
    }
}
