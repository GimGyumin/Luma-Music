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
    /// Downloads the ORIGINAL (full-resolution) cover art from the server and persists it as
    /// a separate original file, caching a 1200 px decode in RAM for immediate hero surfaces.
    /// Used by the library-wide album-cover preloader so artwork is stored at its highest
    /// quality — no server-side `size` downscale and no JPEG re-encode.
    @discardableResult
    func downloadOriginalAndCacheAsHero(
        coverArtId: String, cacheHero: Bool = true, preparationDirectory: URL? = nil,
        playbackPriority: Bool = false) async -> Bool {
        guard !Task.isCancelled else { return false }
        let id = coverArtId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return false }
        let key = "original:\(memoryKey(id: id, tier: .hero))"
        let generation = cacheGeneration
        if let draining = originalFlights[key], draining.task.isCancelled {
            _ = await draining.task.value
            guard isCurrent(generation), !Task.isCancelled else { return false }
            return await downloadOriginalAndCacheAsHero(coverArtId: id, cacheHero: cacheHero,
                                                       preparationDirectory: preparationDirectory,
                                                       playbackPriority: playbackPriority)
        }
        let consumer = UUID()
        if originalFlights[key] == nil {
            let flightID = UUID()
            let producer = Task { @MainActor [weak self] () -> Bool in
                guard let owner = self else { return false }
                defer {
                    if owner.originalFlights[key]?.id == flightID { owner.originalFlights[key] = nil }
                }
                return await owner.performOriginalDownload(coverArtId: id, cacheHero: cacheHero,
                                                          preparationDirectory: preparationDirectory,
                                                          playbackPriority: playbackPriority)
            }
            originalFlights[key] = OriginalFlight(id: flightID, task: producer, consumers: [])
        }
        guard let flight = originalFlights[key] else { return false }
        originalFlights[key]?.consumers.insert(consumer)
        defer { releaseOriginalConsumer(key: key, flightID: flight.id, consumer: consumer) }
        return await withTaskCancellationHandler {
            let result = await flight.task.value
            guard result, isCurrent(generation), !Task.isCancelled else { return false }
            // The producer may be a disk-only preparation request. A joined hero caller
            // still needs its bounded RAM decode; loadPlainDiskCover coalesces that work.
            if cacheHero {
                guard await loadPlainDiskCover(coverArtId: id, tier: .hero) != nil else { return false }
            }
            return isCurrent(generation) && !Task.isCancelled
        } onCancel: {
            Task { @MainActor [weak self] () -> Void in
                self?.releaseOriginalConsumer(key: key, flightID: flight.id, consumer: consumer)
            }
        }
    }

    private func releaseOriginalConsumer(key: String, flightID: UUID, consumer: UUID) {
        guard originalFlights[key]?.id == flightID else { return }
        originalFlights[key]?.consumers.remove(consumer)
        if originalFlights[key]?.consumers.isEmpty == true { originalFlights[key]?.task.cancel() }
    }

    /// Hand off missing originals before iOS can suspend the library preparation task.
    /// Disk filenames and the URLSession registry deduplicate both this batch and UI observers.
    func enqueueBackgroundOriginals(coverIDs: [String], directory: URL) async {
        guard usesBackgroundArtworkSession, !coverIDs.isEmpty else { return }
        let generation = cacheGeneration
        await LumaBackgroundDownloads.artwork.restoreArtworkTasks()
        for id in coverIDs {
            guard isCurrent(generation), !Task.isCancelled, allowsNetworkDownloads else { return }
            guard let url = await libraryService.coverArtURL(id: id, size: nil),
                  let request = try? await artworkRequest(url: url, generation: generation) else { continue }
            guard isCurrent(generation), !Task.isCancelled, allowsNetworkDownloads else { return }
            let original = OriginalArtwork.storageID(id)
            let name = accountScope.map { DownloadService.coverStorageName(for: original, serverId: $0.serverID) } ?? original
            LumaBackgroundDownloads.artwork.enqueueArtwork(request: request,
                destination: directory.appendingPathComponent(name))
        }
    }

    private func performOriginalDownload(coverArtId: String, cacheHero: Bool, preparationDirectory: URL?,
                                         playbackPriority: Bool) async -> Bool {
        let key = memoryKey(id: coverArtId, tier: .hero)
        let generation = cacheGeneration

        // Only a verified original counts as a completed download; tiered caches may be resized.
        let tieredDiskId = OriginalArtwork.storageID(coverArtId)
        if let existing = await diskURL(tieredDiskId, generation: generation) {
            let valid = await Task.detached(priority: .utility) {
                LumaBackgroundDownloads.isValidArtwork(at: existing)
            }.value
            guard isCurrent(generation), !Task.isCancelled else { return false }
            if valid { return true }
            await removeDisk(tieredDiskId, generation: generation)
        }

        guard allowsNetworkDownloads else { return false }
        if shouldSkipNetworkFetch(forKey: key) { return false }
        guard let serverURL = await libraryService.coverArtURL(id: coverArtId, size: nil) else {
            // No account client yet: temporary, so visible covers try again.
            rememberNetworkFailure(forKey: key, generation: generation)
            return false
        }

        if usesBackgroundArtworkSession, !cacheHero, let preparationDirectory {
            do {
                let request = try await artworkRequest(url: serverURL, generation: generation)
                let destinationID = accountScope.map { DownloadService.coverStorageName(for: tieredDiskId, serverId: $0.serverID) } ?? tieredDiskId
                let destination = preparationDirectory.appendingPathComponent(destinationID)
                _ = try await LumaBackgroundDownloads.artwork.download(
                    request: request, clientKey: destinationID, persistentArtworkURL: destination
                )
                guard isCurrent(generation), !Task.isCancelled else { return false }
                originalWasInstalled(coverArtId)
                return true
            } catch {
                if !Self.isCancellation(error) { rememberNetworkFailure(forKey: key, generation: generation) }
                return false
            }
        }

        let gate = playbackPriority ? playbackFetchGate : cacheHero ? fetchGate : preparationFetchGate
        guard await gate.acquire() else { return false }
        defer { await gate.release() }
        guard isCurrent(generation), !Task.isCancelled, allowsNetworkDownloads else { return false }

        let data: Data
        do {
            let session = playbackPriority ? playbackArtworkSession : artworkSession
            let (bytes, response) = try await session.data(for: try await artworkRequest(url: serverURL, generation: generation))
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                rememberNetworkFailure(forKey: key, generation: generation, status: http.statusCode)
                return false
            }
            guard Self.looksLikeImageData(bytes) else {
                rememberNetworkFailure(forKey: key, generation: generation)
                return false
            }
            data = bytes
        } catch {
            if !Self.isCancellation(error) { rememberNetworkFailure(forKey: key, generation: generation) }
            return false
        }

        // Bulk preparation stores original bytes without allocating a 1200px image
        // for every invisible cover. The palette pass needs only a small thumbnail.
        if !cacheHero {
            let valid = await Task.detached(priority: .utility) {
                guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
                return CGImageSourceGetCount(source) > 0 && CGImageSourceGetStatus(source) == .statusComplete
            }.value
            guard valid, isCurrent(generation), !Task.isCancelled else { return false }
            await persistDisk(data, id: tieredDiskId, generation: generation)
            guard await diskURL(tieredDiskId, generation: generation) != nil else { return false }
            originalWasInstalled(coverArtId)
            return true
        }

        // Decode a hero thumbnail for immediate RAM display (ImageIO reads only what it needs).
        guard await decodeGate.acquire() else { return false }
        guard isCurrent(generation), !Task.isCancelled else { await decodeGate.release(); return false }
        let decodedHero: PlatformImage? = await Task.detached(priority: .utility) {
            ArtworkImageCache.thumbnailImage(from: data, maxDimension: ArtworkTier.hero.decodePixels)
        }.value
        await decodeGate.release()
        guard isCurrent(generation), !Task.isCancelled else { return false }
        guard let heroImage = decodedHero else {
            rememberNetworkFailure(forKey: key, generation: generation)
            return false
        }
        // Validate with ImageIO, then save the response verbatim. Never promote a resized @hero file.
        await persistDisk(data, id: tieredDiskId, generation: generation)
        let originalURL = await diskURL(tieredDiskId, generation: generation)
        guard isCurrent(generation), !Task.isCancelled else { return false }
        dropDecodedTiers(of: coverArtId, forgettingFailures: false)
        failedNetworkLoadUntil.removeValue(forKey: key)
        missingLocalCovers.removeValue(forKey: coverArtId)
        invalidatePreparedPalette(for: coverArtId)
        store(image: heroImage, forKey: key, generation: generation, coverArtId: coverArtId)
        if let originalURL {
            localImageSources.insert(originalURL.path, forKey: key, cost: 1)
            NotificationCenter.default.post(name: OriginalArtwork.didInstall, object: coverArtId)
        }
        // A full disk must not discard the already-decoded sleeve. Display can
        // use this RAM image, while download completion still requires the file.
        Logger.artworkCache.debug(
            "[NET-COVER] original done id=\(coverArtId, privacy: .public) bytes=\(data.count, privacy: .public)"
        )
        return await diskURL(tieredDiskId, generation: generation) != nil
    }

    func originalWasInstalled(_ coverArtId: String) {
        missingLocalCovers.removeValue(forKey: coverArtId)
        invalidatePreparedPalette(for: coverArtId)
        dropDecodedTiers(of: coverArtId, forgettingFailures: true)
        NotificationCenter.default.post(name: OriginalArtwork.didInstall, object: coverArtId)
    }

    private func artworkRequest(url: URL, generation: Int) async throws -> URLRequest {
        guard isCurrent(generation), !Task.isCancelled else { throw CancellationError() }
        var outgoing = URLRequest(url: url)
        ArtworkNetworkPolicy.apply(to: &outgoing)
        guard let accountService else { return outgoing }
        guard let identity = accountScope else { throw CancellationError() }
        let context = try await accountService.requestContext(serverID: identity.serverID)
        guard context.identity == identity, isCurrent(generation) else { throw CancellationError() }
        for (header, value) in context.credentials.customHeaders {
            outgoing.setValue(value, forHTTPHeaderField: header)
        }
        return outgoing
    }

    func loadUncached(
        coverArtId: String,
        key: String,
        tier: ArtworkTier,
        allowNetwork: Bool,
        playbackPriority: Bool
    ) async -> PlatformImage? {
        let generation = cacheGeneration
        guard key == memoryKey(id: coverArtId, tier: tier), !Task.isCancelled else { return nil }
        let pixelLimit = tier.decodePixels

        // Another waiter may have filled RAM while we were scheduled.
        if let hit = recentlyUsedImage(forKey: key) { return hit }

        // Permanent download artwork predates the tiered cache. Resolve it before any server
        // request or derivative cache, so offline downloads remain the source of truth.
        if let downloaded = await loadPlainDiskCover(coverArtId: coverArtId, tier: tier) {
            return downloaded
        }
        guard !Task.isCancelled else { return nil }

        // 2. Disk hit — tiered file only (`{id}@thumb` / `{id}@hero`).
        let tieredDiskId = Self.tieredDiskID(coverArtId, tier)
        if let localURL = await diskURL(tieredDiskId, generation: generation) {
            // A large but valid local image is still a cache hit. Downsample it locally;
            // deleting it before decoding needlessly downloads the same artwork again.
            do {
                let gateStart = CFAbsoluteTimeGetCurrent()
                guard await decodeGate.acquire() else { return nil }
                guard isCurrent(generation), !Task.isCancelled else { await decodeGate.release(); return nil }
                let gateMs = Int((CFAbsoluteTimeGetCurrent() - gateStart) * 1000)
                let spawnStart = CFAbsoluteTimeGetCurrent()
                let diskResult = await Task.detached(priority: .utility) {
                    // `exec` exposes thread-pool starvation: on a cold start the detached body can
                    // wait for a worker, which previously showed up as "decode" cost. `wall` minus
                    // the measured work reveals descheduling mid-decode.
                    let workStart = CFAbsoluteTimeGetCurrent()
                    let execMs = Int((workStart - spawnStart) * 1000)
                    let readStart = CFAbsoluteTimeGetCurrent()
                    guard let data = try? Data(contentsOf: localURL), !data.isEmpty else {
                        return (nil as PlatformImage?, 0, 0, false, "unknown")
                    }
                    let diskMs = ArtworkImageCache.elapsedMilliseconds(since: readStart)
                    let decodeClock = CFAbsoluteTimeGetCurrent()
                    let decodedImage = ArtworkImageCache.thumbnailImage(from: data, maxDimension: pixelLimit)
                    let decodeMs = ArtworkImageCache.elapsedMilliseconds(since: decodeClock)
                    let wallMs = ArtworkImageCache.elapsedMilliseconds(since: workStart)
                    let slow = wallMs + gateMs > 800
                    let isJPEG = data.count >= 2 && data[0] == 0xFF && data[1] == 0xD8
                    let uti = ArtworkImageCache.imageUTIHint(for: data)
                    if slow {
                        Logger.artworkCache.warning(
                            "[DISK-SLOW] id=\(coverArtId, privacy: .public) tier=\(tier.rawValue, privacy: .public) gate=\(gateMs)ms exec=\(execMs)ms disk=\(diskMs)ms decode=\(decodeMs)ms wall=\(wallMs)ms bytes=\(data.count) uti=\(uti, privacy: .public)"
                        )
                    } else {
                        Logger.artworkCache.debug(
                            "[DISK] id=\(coverArtId, privacy: .public) tier=\(tier.rawValue, privacy: .public) gate=\(gateMs)ms exec=\(execMs)ms disk=\(diskMs)ms decode=\(decodeMs)ms wall=\(wallMs)ms bytes=\(data.count)"
                        )
                    }
                    // Gate wait and scheduling time are contention, not a property of the
                    // file. Counting them re-encoded the same JPEG (losing quality and
                    // rewriting the content store) on every busy scroll or cold start.
                    let decodeBound = decodeMs > 800
                    // The bytes are already read off the main actor; their count replaces the
                    // `stat` that used to run on the main actor before the decode.
                    let oversized = ArtworkImageCache.diskFileLooksOversized(byteCount: data.count, tier: tier)
                    return (decodedImage, decodeMs, data.count, !isJPEG || decodeBound || oversized, uti)
                }.value
                await decodeGate.release()
                if let image = diskResult.0 {
                    guard isCurrent(generation), !Task.isCancelled else { return nil }
                    store(image: image, forKey: key, generation: generation, coverArtId: coverArtId)
                    // Migrate non-JPEG / slow-to-decode covers to opaque downscaled JPEG once.
                    if diskResult.3 {
                        Task { [weak self] () -> Void in
                            let jpeg = await Task.detached(priority: .utility) {
                                image.jpgData(quality: 0.85)
                            }.value
                            guard let self, let jpeg, self.isCurrent(generation),
                                  !Task.isCancelled else { return }
                            await self.persistDisk(jpeg, id: tieredDiskId, generation: generation)
                        }
                    }
                    Logger.artworkCache.debug(
                        "ArtworkImageCache: disk hit \(coverArtId, privacy: .public) tier=\(tier.rawValue, privacy: .public) (\(self.decodedImages.count, privacy: .public)/\(self.decodedImages.countLimit, privacy: .public))"
                    )
                    return image
                }
                // Corrupt tiered file — remove so the next attempt refetches.
                await removeDisk(tieredDiskId, generation: generation)
            }
        }

        // Full-library downloads store hero files; smaller surfaces must reuse them offline.
        if tier != .hero,
           let heroURL = await diskURL(Self.tieredDiskID(coverArtId, .hero), generation: generation) {
            guard await decodeGate.acquire() else { return nil }
            guard isCurrent(generation), !Task.isCancelled else { await decodeGate.release(); return nil }
            let result = await Task.detached(priority: .utility) {
                guard let data = try? Data(contentsOf: heroURL),
                      let image = ArtworkImageCache.thumbnailImage(from: data, maxDimension: pixelLimit) else {
                    return (nil as PlatformImage?, nil as Data?)
                }
                return (image, image.jpgData(quality: 0.85))
            }.value
            await decodeGate.release()
            if let image = result.0 {
                guard isCurrent(generation), !Task.isCancelled else { return nil }
                if let data = result.1 { await persistDisk(data, id: tieredDiskId, generation: generation) }
                store(image: image, forKey: key, generation: generation, coverArtId: coverArtId)
                return image
            }
        }

        guard allowNetwork, allowsNetworkDownloads else { return nil }

        // 3. Server fetch — never open cover-art HTTP while backgrounded (iOS deprioritizes
        // plain HTTP and it contends with the audio stream during auto-skip).
        if !playbackPriority, UIApplication.shared.applicationState == .background {
            Logger.artworkCache.debug(
                "[NET-COVER] skipped (background) id=\(coverArtId, privacy: .public) tier=\(tier.rawValue, privacy: .public)"
            )
            if tier != .thumb {
                if let thumb = cached(for: coverArtId, tier: .thumb) { return thumb }
                return await load(coverArtId: coverArtId, tier: .thumb, allowNetwork: false)
            }
            return nil
        }

        // A retry after a temporary failure goes straight to the resized cover below.
        let originalFailedBefore = failedNetworkLoadUntil[key]?.transient == true
        if shouldSkipNetworkFetch(forKey: key) {
            if tier != .thumb {
                if let thumb = cached(for: coverArtId, tier: .thumb) { return thumb }
                return await load(coverArtId: coverArtId, tier: .thumb, allowNetwork: false)
            }
            return nil
        }

        if tier == .hero, !originalFailedBefore {
            // The first large-surface request joins the same original flight as
            // explicit downloads/library preparation. Store untouched bytes once;
            // only the RAM decode is bounded to the display tier.
            if await downloadOriginalAndCacheAsHero(coverArtId: coverArtId, cacheHero: true,
                                                    playbackPriority: playbackPriority) {
                return await loadPlainDiskCover(coverArtId: coverArtId, tier: .hero)
            }
            if let hero = cached(for: coverArtId, tier: .hero) { return hero }
            // A multi-megabyte original can time out on a slow link every time it is tried.
            // The server's resized copy is a fraction of that size.
            guard !Task.isCancelled, isCurrent(generation), failedNetworkLoadUntil[key]?.transient == true else {
                if let thumb = cached(for: coverArtId, tier: .thumb) { return thumb }
                return await load(coverArtId: coverArtId, tier: .thumb, allowNetwork: false)
            }
        }

        let gate = playbackPriority ? playbackFetchGate : fetchGate
        guard await gate.acquire() else { return nil }
        // Every path below hands the fetch slot back exactly once.
        let outcome: PlatformImage?
        if !isCurrent(generation) || Task.isCancelled || !allowsNetworkDownloads {
            outcome = nil
        } else if let hit = recentlyUsedImage(forKey: key) {
            outcome = hit
        } else {
            Logger.artworkCache.debug("[NET-COVER] start id=\(coverArtId, privacy: .public) tier=\(tier.rawValue, privacy: .public) size=\(pixelLimit)px")
            outcome = await serverFetch(coverArtId: coverArtId, key: key, tier: tier, generation: generation,
                                        playbackPriority: playbackPriority)
        }
        await gate.release()
        if outcome == nil, tier == .hero, isCurrent(generation), !Task.isCancelled {
            return await load(coverArtId: coverArtId, tier: .thumb, allowNetwork: false)
        }
        return outcome
    }

    private func serverFetch(coverArtId: String, key: String, tier: ArtworkTier, generation: Int,
                             playbackPriority: Bool) async -> PlatformImage? {
        guard isCurrent(generation), !Task.isCancelled, allowsNetworkDownloads else { return nil }
        let pixelLimit = tier.decodePixels
        guard let serverURL = await libraryService.coverArtURL(id: coverArtId, size: pixelLimit) else {
            rememberNetworkFailure(forKey: key, generation: generation)
            return nil
        }
        let t0 = Date()
        let data: Data
        do {
            let session = playbackPriority ? playbackArtworkSession : artworkSession
            let (bytes, response) = try await session.data(for: try await artworkRequest(url: serverURL, generation: generation))
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                Logger.artworkCache.warning(
                    "[NET-COVER] failed id=\(coverArtId, privacy: .public) status=\(http.statusCode) duration=\(Int(Date().timeIntervalSince(t0) * 1000))ms"
                )
                rememberNetworkFailure(forKey: key, generation: generation, status: http.statusCode)
                return nil
            }
            guard Self.looksLikeImageData(bytes) else {
                Logger.artworkCache.warning(
                    "[NET-COVER] failed (not image) id=\(coverArtId, privacy: .public) bytes=\(bytes.count) duration=\(Int(Date().timeIntervalSince(t0) * 1000))ms"
                )
                rememberNetworkFailure(forKey: key, generation: generation)
                return nil
            }
            data = bytes
        } catch {
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            if Self.isCancellation(error) {
                Logger.artworkCache.debug("[NET-COVER] cancelled id=\(coverArtId, privacy: .public) duration=\(ms)ms")
            } else {
                Logger.artworkCache.warning("[NET-COVER] failed id=\(coverArtId, privacy: .public) duration=\(ms)ms error=\(error.logSummary, privacy: .public)")
                rememberNetworkFailure(forKey: key, generation: generation)
            }
            return nil
        }
        guard await decodeGate.acquire() else { return nil }
        guard isCurrent(generation), !Task.isCancelled else { await decodeGate.release(); return nil }
        let (decoded, keepsServerBytes) = await Task.detached(priority: .utility) {
            let image = ArtworkImageCache.thumbnailImage(from: data, maxDimension: pixelLimit)
            let keepsBytes = ArtworkImageCache.shouldPersistServerBytes(
                isJPEG: ArtworkImageCache.imageUTIHint(for: data) == "jpeg",
                sourceMaxPixels: ArtworkImageCache.sourcePixelMaxDimension(of: data),
                byteCount: data.count, tier: tier)
            return (image, keepsBytes)
        }.value
        await decodeGate.release()
        guard let decoded else {
            rememberNetworkFailure(forKey: key, generation: generation)
            Logger.artworkCache.warning("[NET-COVER] failed (decode) id=\(coverArtId, privacy: .public) duration=\(Int(Date().timeIntervalSince(t0) * 1000))ms bytes=\(data.count)")
            return nil
        }
        // A concurrent original download takes precedence over this older network request.
        if let local = await loadPlainDiskCover(coverArtId: coverArtId, tier: tier) { return local }
        // A server-resized JPEG within the tier is stored as received: re-encoding it cost CPU
        // and a second lossy pass. Anything else (PNG, full-size masters) is re-encoded, since a
        // full-res PNG stored as @thumb caused multi-second DISK-SLOW hits.
        let persistData: Data? = if keepsServerBytes {
            data
        } else {
            await Task.detached(priority: .utility) { decoded.jpgData(quality: 0.85) }.value
        }
        guard isCurrent(generation), !Task.isCancelled else { return nil }
        Logger.artworkCache.debug(
            "[NET-COVER] done id=\(coverArtId, privacy: .public) tier=\(tier.rawValue, privacy: .public) duration=\(Int(Date().timeIntervalSince(t0) * 1000))ms bytes=\(persistData?.count ?? 0, privacy: .public)"
        )
        failedNetworkLoadUntil.removeValue(forKey: key)
        store(image: decoded, forKey: key, generation: generation, coverArtId: coverArtId)
        if let persistData {
            await persistDisk(persistData, id: Self.tieredDiskID(coverArtId, tier), generation: generation)
        }
        return decoded
    }

    /// Rejects HTML error pages / empty payloads that ImageIO can't thumbnail.
    nonisolated private static func looksLikeImageData(_ data: Data) -> Bool {
        guard data.count >= 8 else { return false }
        // JPEG
        if data[0] == 0xFF, data[1] == 0xD8 { return true }
        // PNG
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return true }
        // GIF
        if data.starts(with: [0x47, 0x49, 0x46]) { return true }
        // WebP (RIFF....WEBP)
        if data.count >= 12,
           data.starts(with: [0x52, 0x49, 0x46, 0x46]),
           data[8] == 0x57, data[9] == 0x45, data[10] == 0x42, data[11] == 0x50 {
            return true
        }
        // Obvious HTML / JSON error body from reverse proxies.
        if let prefix = String(data: data.prefix(64), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            if prefix.hasPrefix("<!doctype") || prefix.hasPrefix("<html") || prefix.hasPrefix("{") {
                return false
            }
        }
        // Unknown binary — let ImageIO try.
        return true
    }

    /// Cancellation in any of its forms, including URL loading refused by the system's data policy.
    nonisolated private static func isCancellation(_ error: Error) -> Bool {
        let quietURLCodes: [URLError.Code] = [.cancelled, .dataNotAllowed, .internationalRoamingOff]
        switch error {
        case is CancellationError:
            return true
        case let urlError as URLError where quietURLCodes.contains(urlError.code):
            return true
        default:
            let bridged = error as NSError
            return bridged.domain == NSURLErrorDomain && bridged.code == NSURLErrorCancelled
        }
    }

    private func shouldSkipNetworkFetch(forKey key: String) -> Bool {
        guard let failure = failedNetworkLoadUntil[key] else { return false }
        if failure.retryDate > Date(),
           !failure.transient || failure.networkRevision == (serverState?.artworkNetworkRevision ?? 0) {
            Logger.artworkCache.debug("[NET-COVER] skipped recent failure key=\(key, privacy: .public)")
            return true
        }
        failedNetworkLoadUntil.removeValue(forKey: key)
        return false
    }

    private func rememberNetworkFailure(forKey key: String, generation: Int, status: Int? = nil) {
        guard isCurrent(generation), !Task.isCancelled else { return }
        let transient = status.map { $0 == 408 || $0 == 429 || (500..<600).contains($0) } ?? true
        let delay: TimeInterval = transient ? (status == 429 ? 5 : 2) : Self.networkFailureCooldown
        let failure = NetworkFailure(retryDate: Date().addingTimeInterval(delay), transient: transient,
                                     networkRevision: serverState?.artworkNetworkRevision ?? 0)
        failedNetworkLoadUntil.insert(failure, forKey: key, cost: 1)
    }

    /// Whether a server response can be written to the tier file without re-encoding: a JPEG
    /// whose pixels the server already reduced to the tier size and whose file is not oversized.
    nonisolated static func shouldPersistServerBytes(isJPEG: Bool, sourceMaxPixels: Int?, byteCount: Int,
                                                     tier: ArtworkTier) -> Bool {
        guard isJPEG, let sourceMaxPixels, sourceMaxPixels > 0 else { return false }
        return sourceMaxPixels <= tier.decodePixels && !diskFileLooksOversized(byteCount: byteCount, tier: tier)
    }
}
