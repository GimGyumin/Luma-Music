// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Synchronization
import CryptoKit
import ImageIO
import OSLog
import UIKit

extension ArtworkImageCache {
    /// Removes every tier's RAM entries of a cover with their local-source records and,
    /// when asked, their remembered network failures.
    func dropDecodedTiers(of coverArtId: String, forgettingFailures: Bool) {
        for tier in Self.bothTiers {
            let tierKey = memoryKey(id: coverArtId, tier: tier)
            decodedImages.removeValue(forKey: tierKey)
            localImageSources.removeValue(forKey: tierKey)
            if forgettingFailures { failedNetworkLoadUntil.removeValue(forKey: tierKey) }
        }
    }

    func diskURL(_ id: String, generation: Int) async -> URL? {
        guard isCurrent(generation), !Task.isCancelled else { return nil }
        diskCoverResolutionCount += 1
        let resolved: URL?
        if let serverID = accountScope?.serverID {
            resolved = await downloadService.localCoverArtURL(forId: id, serverId: serverID)
        } else {
            resolved = await downloadService.localCoverArtURL(forId: id)
        }
        return isCurrent(generation) && !Task.isCancelled ? resolved : nil
    }

    func persistDisk(_ data: Data, id: String, generation: Int) async {
        guard isCurrent(generation), !Task.isCancelled else { return }
        if let sid = accountScope?.serverID { await downloadService.persistCover(data, forId: id, serverId: sid) }
        else { await downloadService.persistCover(data, forId: id) }
    }

    func removeDisk(_ id: String, generation: Int) async {
        guard isCurrent(generation), !Task.isCancelled else { return }
        if let sid = accountScope?.serverID { await downloadService.removeCover(forId: id, serverId: sid) }
        else { await downloadService.removeCover(forId: id) }
    }

    /// Coalesced, bounded decode of an original or legacy offline download (no network).
    func loadPlainDiskCover(coverArtId: String, tier: ArtworkTier) async -> PlatformImage? {
        let ramKey = memoryKey(id: coverArtId, tier: tier)
        let generation = cacheGeneration
        let storeRevision = DownloadService.coverStoreRevision.load(ordering: .acquiring)
        if missingLocalCovers.value(forKey: coverArtId) == storeRevision { return nil }
        let originalURL = await diskURL(OriginalArtwork.storageID(coverArtId), generation: generation)
        let localURL: URL
        if let originalURL { localURL = originalURL }
        else if let legacy = await diskURL(coverArtId, generation: generation) { localURL = legacy }
        else {
            if isCurrent(generation), !Task.isCancelled {
                missingLocalCovers.insert(storeRevision, forKey: coverArtId, cost: 1)
            }
            return nil
        }
        if localImageSources.value(forKey: ramKey) == localURL.path, let hit = recentlyUsedImage(forKey: ramKey) {
            return hit
        }
        guard isCurrent(generation), !Task.isCancelled else { return nil }
        let flightKey = "\(generation)#local#\(ramKey)#\(localURL.path)"
        if let running = inFlight[flightKey] { return await running.value }
        let decodeTask = Task { @MainActor [weak self] () -> PlatformImage? in
            guard let self else { return nil }
            defer { self.inFlight[flightKey] = nil }
            guard await self.decodeGate.acquire() else { return nil }
            guard self.isCurrent(generation), !Task.isCancelled else { await self.decodeGate.release(); return nil }
            let decoded = await Task.detached(priority: .utility) {
                guard let data = try? Data(contentsOf: localURL), !data.isEmpty else { return nil as PlatformImage? }
                return ArtworkImageCache.thumbnailImage(from: data, maxDimension: tier.decodePixels)
            }.value
            await self.decodeGate.release()
            guard self.isCurrent(generation), !Task.isCancelled else { return nil }
            guard let decoded else { return nil }
            self.localImageSources.insert(localURL.path, forKey: ramKey, cost: 1)
            self.store(image: decoded, forKey: ramKey, generation: generation, coverArtId: coverArtId)
            return decoded
        }
        inFlight[flightKey] = decodeTask
        return await decodeTask.value
    }

    func invalidate(for coverArtId: String) async {
        invalidatePreparedPalette(for: coverArtId)
        let originalKey = "original:\(memoryKey(id: coverArtId, tier: .hero))"
        if let flight = originalFlights[originalKey] {
            flight.task.cancel()
            _ = await flight.task.value
        }
        missingLocalCovers.removeValue(forKey: coverArtId)
        dropDecodedTiers(of: coverArtId, forgettingFailures: true)
        let generation = cacheGeneration
        let diskIDs = Self.bothTiers.map { Self.tieredDiskID(coverArtId, $0) }
            + [coverArtId, OriginalArtwork.storageID(coverArtId)]
        for diskID in diskIDs {
            await removeDisk(diskID, generation: generation)
        }
    }

    func clearCache() {
        presentationKeyPrefix = nil
        presentationKeyServerID = nil
        presentationKeyBaseURL = nil
        presentationKeyUsername = nil
        paletteRevisions.removeAll()
        presentationPreferences.removeAll()
        for flight in originalFlights.values { flight.task.cancel() }
        originalFlights.removeAll()
        for task in inFlight.values { task.cancel() }
        inFlight.removeAll()
        // Visible callers may finish loading, but pre-warning work must not refill RAM.
        cacheGeneration &+= 1
        decodedImages.removeAll()
        localImageSources.removeAll()
        missingLocalCovers.removeAll()
        failedNetworkLoadUntil.removeAll()
    }

    // MARK: - Private

    func synchronizeAccount() {
        let current = accountService.flatMap { service in
            service.state.activeServer.flatMap { try? service.state.requestIdentity(for: $0.id) }
        }
        if current != accountScope {
            clearCache()
            accountScope = current
        }
    }

    func isCurrent(_ generation: Int) -> Bool {
        synchronizeAccount()
        return generation == cacheGeneration
    }

    func memoryKey(id: String, tier: ArtworkTier) -> String {
        synchronizeAccount()
        let scope = accountScope.map { "\($0.serverID.uuidString):\($0.revision)" } ?? "unscoped"
        return "\(scope):\(ArtworkIdentity.key(id))@\(tier.rawValue)"
    }

    func store(image: PlatformImage, forKey key: String, generation: Int, coverArtId: String) {
        guard isCurrent(generation), !Task.isCancelled else { return }
        decodedImages.insert(image, forKey: key, cost: image.decodedMemoryCost)
    }

    private func markRecentlyUsed(_ key: String) {
        decodedImages.touch(key)
    }

    /// The RAM entry for `key`, marked as recently used when present. Never decodes or fetches.
    func recentlyUsedImage(forKey key: String) -> PlatformImage? {
        guard let image = decodedImages[key] else { return nil }
        markRecentlyUsed(key)
        return image
    }

    /// Name of the resized disk derivative for one tier: `{id}@thumb`, `{id}@grid` or `{id}@hero`.
    nonisolated static func tieredDiskID(_ coverArtId: String, _ tier: ArtworkTier) -> String {
        "\(coverArtId)@\(tier.rawValue)"
    }

    /// Max on-disk size before we treat a tier file as a mislabeled master and delete it.
    nonisolated static func diskFileLooksOversized(byteCount: Int, tier: ArtworkTier) -> Bool {
        switch tier {
        case .thumb: return byteCount > 250_000
        case .grid: return byteCount > 1_000_000
        // Allow full-resolution original covers persisted by the album-cover preloader
        // (JPEGs are typically <1MB, but lossless/PNG originals can be several MB).
        case .hero: return byteCount > 15_000_000
        }
    }

    nonisolated static func fileByteCount(at url: URL) -> Int? {
        (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
    }
}
