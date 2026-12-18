// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import MediaPlayer
import OSLog
import UIKit

extension NowPlayingService {
    func refreshArtworkPresentation() async {
        guard let snapshot = currentSong, !snapshot.isLiveStream else { return }
        cancelDedicatedArtwork()
        localArtworkTask?.cancel()
        localArtworkTask = nil
        artworkRetryTask?.cancel()
        artworkRetryTask = nil
        artworkGeneration &+= 1
        let generation = artworkGeneration
        pendingArtwork = nil
        artworkRetryAttempt = 0
        artworkRetryDate = .distantPast
        if #available(iOS 26.0, *) { await LockScreenImmersiveArtwork.cancelMotionDownload() }
        await MainActor.run {
            guard artworkRevision.accept(generation) else { return }
            guard var info = NowPlayingMetadataSink.info else { return }
            if #available(iOS 26.0, *) {
                info.removeValue(forKey: MPNowPlayingInfoProperty3x4AnimatedArtwork)
                info.removeValue(forKey: MPNowPlayingInfoProperty1x1AnimatedArtwork)
            }
            NowPlayingMetadataSink.info = info
            if #available(iOS 27.0, *) {
                (NowPlayingMetadataSink.native as? LumaNativeMediaSession)?.installImmersive(nil,
                    for: info[MPNowPlayingInfoPropertyExternalContentIdentifier] as? String)
            }
        }
        guard generation == artworkGeneration, isCurrent(snapshot) else { return }
        startDedicatedArtwork(for: snapshot, generation: generation)
        if !hasArtwork { await displayArtwork(snapshot) }
    }

    func cancelDedicatedArtwork() {
        dedicatedArtworkTask?.cancel()
        dedicatedArtworkTask = nil
        dedicatedArtworkTaskGeneration = nil
    }

    func canRequestDedicatedArtwork(for snapshot: NowPlayingSnapshot) -> Bool {
        guard #available(iOS 26.0, *) else { return false }
        return AppleArtworkNetworkAccess.isEnabled && applePlaybackArtwork != nil
            && !snapshot.isLiveStream && snapshot.albumId?.isEmpty == false
    }

    func startDedicatedArtwork(for snapshot: NowPlayingSnapshot, generation: Int) {
        guard canRequestDedicatedArtwork(for: snapshot), generation == artworkGeneration, isCurrent(snapshot),
              dedicatedArtworkTaskGeneration != generation, let applePlaybackArtwork else { return }
        cancelDedicatedArtwork()
        dedicatedArtworkTaskGeneration = generation
        dedicatedArtworkTask = Task { [weak self] in
            await self?.resolveDedicatedArtwork(using: applePlaybackArtwork, for: snapshot, generation: generation)
        }
    }

    private func resolveDedicatedArtwork(
        using loader: ApplePlaybackArtworkLoader, for snapshot: NowPlayingSnapshot, generation: Int
    ) async {
        await loadDedicatedArtwork(using: loader, for: snapshot, generation: generation)
        guard !Task.isCancelled, generation == artworkGeneration, isCurrent(snapshot) else { return }
        dedicatedArtworkTask = nil
    }

    private func loadDedicatedArtwork(
        using loader: ApplePlaybackArtworkLoader, for snapshot: NowPlayingSnapshot, generation: Int
    ) async {
        guard #available(iOS 26.0, *), !Task.isCancelled, let key = await loader.key(for: snapshot.albumId) else { return }
        let allowsMotion: @MainActor @Sendable () -> Bool = {
            let server = loader.serverState
            return loader.key(for: key.albumID) == key && server.isOnline
                && (!server.isCellularConnection || AppleArtworkNetworkAccess.allowsCellularMotion)
                && !server.isNetworkConstrained && !ProcessInfo.processInfo.isLowPowerModeEnabled
                && !UIAccessibility.isReduceMotionEnabled
                && AppleArtworkNetworkAccess.isEnabled && AppleArtworkNetworkAccess.lockScreenMotion
        }
        let motionEnabled = await allowsMotion()
        let result = await loader.load(key, includeSquareMotion: motionEnabled)
        guard let artwork = result.image, !Task.isCancelled,
              generation == artworkGeneration, isCurrent(snapshot) else { return }
        let prepared: LockScreenImmersiveArtwork.Prepared?
        let kind = artwork.resource.kind
        var source: URL?
        if motionEnabled, let catalog = result.catalog, kind == .albumTall || kind == .albumSquare {
            let selection = MotionArtworkSelection(catalog: catalog, isArtist: false, order: [kind])
            source = await AppleMusicArtworkProvider.shared.motionURLs(for: selection).first
        }
        if await MainActor.run(body: { ProcessInfo.processInfo.isLowPowerModeEnabled || UIAccessibility.isReduceMotionEnabled }) {
            prepared = nil
        } else if let source, await allowsMotion() {
            prepared = await LockScreenImmersiveArtwork.prepareMotion(artwork, url: source, allowed: allowsMotion)
        } else if kind.isAlbumTall {
            prepared = LockScreenImmersiveArtwork.prepareNativeTall(artwork)
        } else if key.forceImmersive {
            prepared = await LockScreenImmersiveArtwork.prepare(artwork.image)
        } else {
            prepared = nil
        }
        guard let prepared, generation == artworkGeneration, isCurrent(snapshot) else { return }
        await MainActor.run {
            guard !Task.isCancelled, artworkRevision.matches(generation),
                  prepared.moving || artwork.resource.kind.isAlbumTall || ImmersiveArtworkSettings.isForced(),
                  snapshot.publication?.isCurrent != false,
                  var info = NowPlayingMetadataSink.info,
                  snapshot.externalContentIdentifier == nil
                    || (info[MPNowPlayingInfoPropertyExternalContentIdentifier] as? String) == snapshot.externalContentIdentifier else { return }
            // MediaSession requires ordinary artwork alongside an animated asset.
            // The server sleeve may still be loading when the catalog poster arrives.
            if info[MPMediaItemPropertyArtwork] == nil {
                info[MPMediaItemPropertyArtwork] = ArtworkLoader.makeArtwork(prepared.preview)
                NowPlayingMetadataSink.info = info
            }
            if #available(iOS 27.0, *), let native = NowPlayingMetadataSink.native as? LumaNativeMediaSession {
                native.installImmersive(prepared, for: snapshot.externalContentIdentifier)
                artworkRevision.setDedicatedArtwork(true, revision: generation)
            } else if MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys.contains(prepared.mediaPlayerKey) {
                info.removeValue(forKey: MPNowPlayingInfoProperty3x4AnimatedArtwork)
                info.removeValue(forKey: MPNowPlayingInfoProperty1x1AnimatedArtwork)
                info[prepared.mediaPlayerKey] = LockScreenImmersiveArtwork.mediaPlayer(prepared)
                NowPlayingMetadataSink.info = info
                artworkRevision.setDedicatedArtwork(true, revision: generation)
            }
        }
    }

    func refreshDownloadedArtwork(coverID: String) async {
        guard let snapshot = currentSong else { return }
        let prepared = await preparedCoverIdProvider?(snapshot.albumId)
        let key = ArtworkIdentity.key(coverID)
        guard [snapshot.effectiveCoverArtId, prepared].compactMap({ $0 }).contains(where: { ArtworkIdentity.key($0) == key }) else { return }
        guard isCurrent(snapshot) else { return }
        await displayArtwork(snapshot)

    }

    func installForegroundArtworkRetryObserver() {
        guard foregroundRetryObserver == nil else { return }
        foregroundRetryObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            Task { await self.retryPendingArtwork() }
        }
    }

    private func retryPendingArtwork() async {
        let generation = artworkGeneration
        if !(await artworkRevision.hasDedicatedArtwork(generation)),
           generation == artworkGeneration, dedicatedArtworkTask == nil, let currentSong {
            dedicatedArtworkTaskGeneration = nil
            startDedicatedArtwork(for: currentSong, generation: generation)
        }
        if let pendingArtwork { await displayArtwork(pendingArtwork.snapshot) }
    }

    /// Album id → the cover recorded during library preparation (the one a download stored).
    private func preparedCoverArtId(for snapshot: NowPlayingSnapshot) async -> String? {
        guard let preparedCoverIdProvider else { return nil }
        return await MainActor.run { preparedCoverIdProvider(snapshot.albumId) }
    }

    /// RAM → the downloaded cover → tiered/offline disk; `nil` when this candidate has no local copy.
    ///
    /// Local only on purpose, so `displayArtwork` can check *every* candidate before a single server
    /// request is made. The download's own file (`coverarts/<id>`, written verbatim at full resolution)
    /// comes before the streaming cache: it is the cover the listener chose to keep, the only cover that
    /// exists offline, and the same image the in-app player shows for a downloaded album.
    private func lockScreenArtwork(coverArtId: String) async -> PlatformImage? {
        if let downloaded = await artworkImageCache.loadPlainDiskCover(coverArtId: coverArtId, tier: .hero) {
            Logger.nowPlaying.info(
                "[NOWPLAYING-ARTWORK] '\(coverArtId, privacy: .public)' served from the downloaded cover"
            )
            return downloaded
        }
        if let image = await artworkImageCache.load(coverArtId: coverArtId, tier: .hero, allowNetwork: false) { return image }
        return nil
    }

    /// Attaches `image` to the Now Playing dictionary and maintains the retry bookkeeping.
    ///
    /// An image that exists but cannot be attached — the system dictionary was momentarily absent, or
    /// still carried the outgoing track's identifier — is kept pending instead of dropped, so the next
    /// position push retries it; dropping it here left the lock screen blank until the following track.
    private func finishArtwork(
        _ image: PlatformImage,
        snapshot: NowPlayingSnapshot,
        generation: Int
    ) async -> Bool {
        let installed = await installArtwork(
            ArtworkLoader.makeArtwork(image),
            for: snapshot,
            generation: generation
        )
        if installed, generation == artworkGeneration {
            // Publish the square sleeve immediately. Tall preparation must not keep
            // another metadata update from recognizing this completed local image.
            finalArtworkImage = image
            hasArtwork = true
            pendingArtwork = nil
        }
        if installed, #available(iOS 27.0, *),
           ImmersiveArtworkSettings.isForced(),
           let prepared = await LockScreenImmersiveArtwork.prepare(image) {
            await MainActor.run {
                guard artworkRevision.matches(generation), !artworkRevision.hasDedicatedArtwork(generation),
                      ImmersiveArtworkSettings.isForced() else { return }
                (NowPlayingMetadataSink.native as? LumaNativeMediaSession)?.installImmersive(prepared,
                    for: snapshot.externalContentIdentifier)
            }
        } else if installed, #available(iOS 26.0, *),
           ImmersiveArtworkSettings.isForced(),
           MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys.contains(MPNowPlayingInfoProperty3x4AnimatedArtwork),
           let tall = await LockScreenImmersiveArtwork.make(image) {
            await MainActor.run {
                guard artworkRevision.matches(generation), !artworkRevision.hasDedicatedArtwork(generation),
                      ImmersiveArtworkSettings.isForced(),
                      var info = NowPlayingMetadataSink.info else { return }
                info[MPNowPlayingInfoProperty3x4AnimatedArtwork] = tall
                NowPlayingMetadataSink.info = info
            }
        }
        if installed, generation == artworkGeneration {
            pendingArtwork = nil
            hasArtwork = true
            artworkRetryAttempt = 0
            artworkRetryDate = .distantPast
        } else if generation == artworkGeneration {
            pendingArtwork = pendingArtwork ?? (snapshot, snapshot.artworkHeaders)
        }
        return installed
    }

    private func artworkCandidates(for snapshot: NowPlayingSnapshot) async -> [String] {
        if let explicit = snapshot.coverArtId?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
            return [explicit]
        }
        return ArtworkIdentity.distinct([await preparedCoverArtId(for: snapshot), snapshot.albumId,
            snapshot.effectiveCoverArtId].compactMap { $0 })
    }

    /// Start permanent-cover decoding as soon as text metadata is published. This
    /// path never waits for server-client construction, credentials or HTTP.
    func displayLocalArtwork(_ snapshot: NowPlayingSnapshot) async {
        let generation = artworkGeneration
        for id in await artworkCandidates(for: snapshot) {
            guard !Task.isCancelled, generation == artworkGeneration, isCurrent(snapshot) else { return }
            if let image = await artworkImageCache.loadPlainDiskCover(coverArtId: id, tier: .hero) {
                guard !Task.isCancelled, generation == artworkGeneration, isCurrent(snapshot) else { return }
                _ = await finishArtwork(image, snapshot: snapshot, generation: generation)
                return
            }
        }
    }

    /// Attempts to resolve artwork for `snapshot` from cache or network and attaches it to
    /// the current Now Playing info. Clears `pendingArtwork` on success so a background
    /// auto-advance gets a best-effort foreground backfill without stomping newer tracks.
    func displayArtwork(_ snapshot: NowPlayingSnapshot) async {
        guard isCurrent(snapshot) else { return }
        let generation = artworkGeneration
        startDedicatedArtwork(for: snapshot, generation: generation)
        guard artworkLoadGeneration != generation else { return }
        artworkLoadGeneration = generation
        defer { if artworkLoadGeneration == generation { artworkLoadGeneration = nil } }

        let candidateIds = await artworkCandidates(for: snapshot)
        Logger.nowPlaying.debug(
            "[NOWPLAYING-ARTWORK] candidates for '\(snapshot.title, privacy: .private)': \(candidateIds.joined(separator: ", "), privacy: .public)"
        )

        // Search *all* candidates for permanent originals before accepting any derivative.
        for id in candidateIds {
            if let image = await artworkImageCache.loadPlainDiskCover(coverArtId: id, tier: .hero) {
                guard generation == artworkGeneration, isCurrent(snapshot) else { return }
                _ = await finishArtwork(image, snapshot: snapshot, generation: generation)
                return
            }
        }

        // Every candidate is checked locally first. A network fetch for candidate #1 used to end the
        // search before candidate #2 — the song's own id, which is the id a download stores its cover
        // file under — had been tried at all, so the lock screen could keep showing a server downscale
        // instead of the downloaded cover.
        for coverArtId in candidateIds {
            guard generation == artworkGeneration, isCurrent(snapshot) else { return }
            if let cachedImage = await lockScreenArtwork(coverArtId: coverArtId) {
                guard generation == artworkGeneration, isCurrent(snapshot) else { return }
                _ = await finishArtwork(cachedImage, snapshot: snapshot, generation: generation)
                return
            }
        }

        // Paint a small cached sleeve immediately, but keep resolving the hero tier.
        // A thumbnail is a useful first frame, not the final full-screen artwork.
        // The grid tier (480 px) is what shelves and grids already decoded, so it is often on disk when the
        // 1200 px hero is not, and it is sharper than the thumbnail.
        var showsLocalPreview = false
        for coverArtId in candidateIds {
            var sleeve = await artworkImageCache.load(coverArtId: coverArtId, tier: .grid, allowNetwork: false)
            if sleeve == nil { sleeve = await artworkImageCache.load(coverArtId: coverArtId, tier: .thumb, allowNetwork: false) }
            if let thumbnail = sleeve {
                guard generation == artworkGeneration, isCurrent(snapshot) else { return }
                let installed = await installArtwork(ArtworkLoader.makeArtwork(thumbnail), for: snapshot,
                                                     generation: generation, isPreview: true)
                guard generation == artworkGeneration, isCurrent(snapshot) else { return }
                if installed { hasArtwork = true }
                showsLocalPreview = installed
                // Keep upgrade retries bounded; preview publication must not reset
                // the failure count each time the same thumbnail is found again.
                pendingArtwork = (snapshot, snapshot.artworkHeaders)
                break
            }
        }

        // Nothing local matched. Only now is a server request justified: each candidate through the
        // shared authenticated pipeline, then the snapshot's own URL below. The 1200 px hero can take
        // seconds on a slow link, so a 480 px sleeve is fetched beside it and shown as soon as it lands,
        // unless a saved copy is already on screen.
        let earlyPreview = showsLocalPreview ? nil : Task { [weak self] in
            await self?.installEarlyPreview(candidateIds, snapshot: snapshot, generation: generation)
        }
        defer { earlyPreview?.cancel() }
        for coverArtId in candidateIds {
            guard generation == artworkGeneration, isCurrent(snapshot) else { return }
            guard let fetched = await artworkImageCache.load(
                coverArtId: coverArtId,
                tier: .hero,
                allowNetwork: true,
                playbackPriority: true
            ) else { continue }
            guard generation == artworkGeneration, isCurrent(snapshot) else { return }
            _ = await finishArtwork(fetched, snapshot: snapshot, generation: generation)
            return
        }

        guard generation == artworkGeneration, isCurrent(snapshot) else { return }
        // No candidate resolved locally — every disk tier (including the downloaded cover) missed, so
        // log the ids that were tried: a blank lock screen for a downloaded album almost always means
        // the cover id the snapshot carries is not the id the download stored its file under.
        if !candidateIds.isEmpty {
            Logger.nowPlaying.info(
                "[NOWPLAYING-ARTWORK] no local cover for the current track — every candidate id missed on disk"
            )
        }
        // Fetch artwork in the background too. The previous background guard left the
        // lock screen / Apple Watch without cover art for Siri-started or auto-advanced
        // tracks, because a cover is rarely cached before its first play. The loader is a
        // separate, timeout-bounded URLSession that can't starve the audio stream; on
        // failure `pendingArtwork` still defers a best-effort foreground retry.
        guard let artworkURL = snapshot.artworkURL else {
            if candidateIds.isEmpty {
                Logger.nowPlaying.warning(
                    "[NOWPLAYING-ARTWORK] nothing to load for '\(snapshot.title, privacy: .private)' — no cover id and no artwork URL"
                )
            }
            await scheduleArtworkRetry(snapshot, generation: generation)
            return
        }
        // The URL fallback follows the same cellular/offline policy as the shared cache.
        let allowsNetwork = await artworkImageCache.allowsNetworkDownloads
        guard artworkURL.isFileURL || allowsNetwork else {
            await scheduleArtworkRetry(snapshot, generation: generation)
            return
        }
        guard let artwork = await artworkLoader.artwork(for: artworkURL, headers: snapshot.artworkHeaders) else {
            await scheduleArtworkRetry(snapshot, generation: generation)
            return
        }
        guard generation == artworkGeneration, isCurrent(snapshot) else { return }
        let installed = await installArtwork(artwork, for: snapshot, generation: generation)
        if installed, generation == artworkGeneration {
            pendingArtwork = nil
            hasArtwork = true
            artworkRetryAttempt = 0
            artworkRetryDate = .distantPast
        } else {
            await scheduleArtworkRetry(snapshot, generation: generation)
        }
    }

    /// First frame for a cover that exists only on the server. It never replaces the hero: once the final
    /// image is attached, or the track has changed, a late preview is dropped.
    private func installEarlyPreview(_ ids: [String], snapshot: NowPlayingSnapshot, generation: Int) async {
        for id in ids {
            guard !Task.isCancelled, generation == artworkGeneration, isCurrent(snapshot),
                  finalArtworkImage == nil else { return }
            guard let image = await artworkImageCache.load(
                coverArtId: id, tier: .grid, allowNetwork: true, playbackPriority: true
            ) else { continue }
            guard !Task.isCancelled, generation == artworkGeneration, isCurrent(snapshot),
                  finalArtworkImage == nil else { return }
            let installed = await installArtwork(ArtworkLoader.makeArtwork(image), for: snapshot,
                                                 generation: generation, isPreview: true)
            guard generation == artworkGeneration, finalArtworkImage == nil else { return }
            if installed {
                hasArtwork = true
                // The hero is still owed; keep it pending so a failure retries it.
                pendingArtwork = pendingArtwork ?? (snapshot, snapshot.artworkHeaders)
            }
            return
        }
    }

    private func scheduleArtworkRetry(_ snapshot: NowPlayingSnapshot, generation: Int) async {
        guard generation == artworkGeneration, isCurrent(snapshot) else { return }
        pendingArtwork = (snapshot, snapshot.artworkHeaders)
        artworkRetryAttempt += 1
        artworkRetryDate = Date().addingTimeInterval(Self.artworkRetryDelay(afterFailure: artworkRetryAttempt))
        // Retry on a timer: position pushes, which also retry, do not arrive in the background.
        guard artworkRetryAttempt < Self.maximumArtworkRetryAttempts else { return }
        artworkRetryTask?.cancel()
        let wait = artworkRetryDate.timeIntervalSinceNow
        artworkRetryTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, wait))) } catch { return }
            await self?.retryArtwork(snapshot, generation: generation)
        }
    }

    private func retryArtwork(_ snapshot: NowPlayingSnapshot, generation: Int) async {
        guard !Task.isCancelled, generation == artworkGeneration, isCurrent(snapshot) else { return }
        artworkRetryTask = nil
        await displayArtwork(snapshot)
    }

    /// Artwork commonly finishes after one or more position pushes. Merge only the artwork
    /// into the current dictionary so a delayed image can never rewind the system scrubber
    /// with the snapshot position captured at track start.
    func installArtwork(
        _ artwork: MPMediaItemArtwork,
        for snapshot: NowPlayingSnapshot,
        generation: Int,
        isPreview: Bool = false
    ) async -> Bool {
        await MainActor.run {
            guard artworkRevision.matches(generation),
                  var info = NowPlayingMetadataSink.info else {
                Logger.nowPlaying.warning(
                    "[NOWPLAYING-ARTWORK] dropped for '\(snapshot.title, privacy: .private)' — Now Playing dictionary unavailable or superseded"
                )
                return false
            }
            if let expected = snapshot.externalContentIdentifier,
               let current = info[MPNowPlayingInfoPropertyExternalContentIdentifier] as? String,
               current != expected {
                Logger.nowPlaying.warning(
                    "[NOWPLAYING-ARTWORK] dropped for '\(snapshot.title, privacy: .private)' — the Now Playing slot belongs to another item"
                )
                return false
            }
            if isPreview, let current = info[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork,
               max(current.bounds.width, current.bounds.height) > max(artwork.bounds.width, artwork.bounds.height) {
                return true
            }
            info[MPMediaItemPropertyArtwork] = artwork
            NowPlayingMetadataSink.info = info
            Logger.nowPlaying.debug(
                "[NOWPLAYING-ARTWORK] installed for '\(snapshot.title, privacy: .private)'"
            )
            return true
        }
    }

    func isCurrent(_ snapshot: NowPlayingSnapshot) -> Bool {
        guard let currentSong else { return false }
        if let current = currentSong.publication, let candidate = snapshot.publication,
           current.context.epoch != candidate.context.epoch { return false }
        if currentSong.queueIndex != snapshot.queueIndex { return false }
        if currentSong.trackId != nil || snapshot.trackId != nil {
            return currentSong.trackId == snapshot.trackId
        }
        return currentSong.title == snapshot.title
            && currentSong.artist == snapshot.artist
            && currentSong.album == snapshot.album
            && currentSong.coverArtId == snapshot.coverArtId
            && currentSong.isLiveStream == snapshot.isLiveStream
    }
}
