// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import ImageIO
import SwiftSonic
import OSLog
import UIKit

/// UI-observable progress for the full-library album cover download.

extension AlbumCoverPreloadService {
    func finishBackgroundSubmission() {
        guard submissionTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(submissionTask)
        submissionTask = .invalid
    }

    func deferRemainingDownloads() {
        isDeferred = true
        requestBackgroundContinuation?()
        startDownloadPassIfNeeded()
    }

    func downloadAllCovers(resumeDeferred: Bool = true, onProgress: (@MainActor (Int, Int, String?) -> Void)? = nil) async {
        guard !isResettingAccount, !Task.isCancelled else { return }
        // A local-only analysis pass does not satisfy a request to download originals.
        while isPreparingCachedThemes, !Task.isCancelled, !isResettingAccount {
            try? await Task.sleep(for: .milliseconds(250))
        }
        guard !isResettingAccount, !Task.isCancelled else { return }
        startDownloadPassIfNeeded()
        var reported = -1
        while activePass, !Task.isCancelled {
            if !state.isResolvingInventory, reported != state.availableCompleted {
                reported = state.availableCompleted
                onProgress?(state.availableCompleted, state.libraryTotal, activeCoverArtId)
            }
            // Nobody draws progress for a background-task caller; waking the main actor five
            // times a second for a pass that can run for an hour only costs battery.
            try? await Task.sleep(for: onProgress == nil ? .seconds(2) : .milliseconds(200))
        }
        if !Task.isCancelled { onProgress?(state.availableCompleted, state.libraryTotal, activeCoverArtId) }
    }

    func startDownloadPassIfNeeded() {
        guard !activePass, !isResettingAccount else { return }
        guard artworkImageCache.allowsNetworkDownloads, serverState?.isCellularConnection != true else {
            state.errorMessage = serverState?.isOnline == false
                ? URLError(.notConnectedToInternet).localizedDescription
                : String(localized: "Connect to Wi-Fi to download artwork.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
            return
        }
        beginPass()
        downloadTask = Task { [weak self] in
            guard let self else { return }
            await self.performDownloadPass()
            self.downloadTask = nil
        }
    }

    func performDownloadPass() async {
        defer { endPass() }
        await restoreCompletedInventory()
        do {
            let albums = try await libraryService.allAlbums()
            let songCovers = try await songCoverProvider?() ?? [:]
            try Task.checkCancellation()
            let succeeded = await runCoverPass(albums: albums, additionalCoverIDs: Array(songCovers.values))
            state.isComplete = succeeded
            snapshotStore.finishedFullPass = succeeded
            if succeeded { snapshotStore.snapshot = Self.snapshot(from: albums).merging(songCovers) { _, song in song } }
        } catch {
            guard !Task.isCancelled else { return }
            state.errorMessage = error.localizedDescription
            reportPreparation?(.init(phase: .failed, coversCompleted: state.availableCompleted, coversTotal: state.libraryTotal))
        }
    }

    func beginPass() {
        // This short execution window is only for discovering/submitting work. Downloads
        // themselves belong to URLSession and do not require the application to keep running.
        submissionTask = UIApplication.shared.beginBackgroundTask(withName: "Queue album covers") { [weak self] in
            Task { @MainActor in self?.finishBackgroundSubmission() }
        }
        activePass = true
        lastPassEndedWithFailures = false
        state.isResolvingInventory = true
        state.errorMessage = nil
        activeCoverArtId = nil
        requestBackgroundContinuation?()
    }

    func endPass() {
        finishBackgroundSubmission()
        activePass = false
        state.isDownloading = false
        state.isAnalyzingColors = false
        state.isResolvingInventory = false
        if !state.isComplete, state.total > 0, !lastPassEndedWithFailures, !isResettingAccount {
            requestBackgroundContinuation?()
        }
    }

    static func coverIDs(for albums: [AlbumID3], songCoverIDs: [String] = []) -> [String] {
        ArtworkIdentity.distinct(albums.compactMap(\.coverArt) + songCoverIDs)
    }

    func runCoverPass(
        albums: [AlbumID3],
        additionalCoverIDs: [String] = [],
        onProgress: (@MainActor (Int, Int, String?) -> Void)? = nil
    ) async -> Bool {
        let succeeded = await downloadCovers(for: albums, additionalCoverIDs: additionalCoverIDs, onProgress: onProgress)
        state.isComplete = succeeded
        if succeeded { state.isDownloading = false }
        reportPreparation?(LibraryPreparationProgress(
            phase: Task.isCancelled ? .idle : succeeded ? .complete : .failed,
            coversCompleted: state.availableCompleted,
            coversTotal: state.libraryTotal
        ))
        return succeeded
    }

    func downloadCovers(
        for albums: [AlbumID3],
        additionalCoverIDs: [String] = [],
        onProgress: (@MainActor (Int, Int, String?) -> Void)? = nil
    ) async -> Bool {
        guard !isResettingAccount, !Task.isCancelled else { return false }
        let allIDs = Self.coverIDs(for: albums, songCoverIDs: additionalCoverIDs)
        var seenThemeIDs = Set<String>()
        let themeIDs = (albums.compactMap(\.coverArt) + additionalCoverIDs).compactMap { value -> String? in
            let id = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return !id.isEmpty && seenThemeIDs.insert(id).inserted ? id : nil
        }
        // Resuming must not fetch what a previous pass already wrote: the hero file on disk is that
        // pass's record of progress. So only the missing covers are queued — and only they are
        // counted, so the progress shown is the work that is actually left. The per-cover check in
        // `downloadOriginalAndCacheAsHero` stays as the authoritative gate; this is the cheap probe
        // that avoids it.
        let directory = coversDirectory
        let serverID = serverState?.activeServer?.id
        let revision = serverState?.accountRevision
        let prepared = await Task.detached(priority: .utility) {
            guard let directory else { return Set<String>() }
            let expected = Set(allIDs.map { id in
                let original = OriginalArtwork.storageID(id)
                return serverID.map { DownloadService.coverStorageName(for: original, serverId: $0) } ?? original
            })
            if let serverID, let record = ArtworkCompletionInventory.load(directory: directory, serverID: serverID) {
                let prepared = Set(record.files.map(\.name))
                if expected.isSubset(of: prepared) { return prepared }
            }
            try? ArtworkContentStore.reconcile(directory: directory)
            var names = Set((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
            // Promote old entity-keyed files before filtering the work list. A cache-key
            // improvement must not force the listener to download prepared images again.
            if let serverID {
                for id in albums.compactMap(\.coverArt) + additionalCoverIDs {
                    let original = OriginalArtwork.storageID(id)
                    let old = DownloadService.legacyCoverStorageName(for: original, serverId: serverID)
                    let shared = DownloadService.coverStorageName(for: original, serverId: serverID)
                    if names.contains(old), !names.contains(shared) {
                        do {
                            try FileManager.default.moveItem(at: directory.appendingPathComponent(old), to: directory.appendingPathComponent(shared))
                            names.insert(shared)
                        } catch { }
                    }
                }
            }
            return Set(expected.intersection(names).filter { name in
                return LumaBackgroundDownloads.isValidArtwork(at: directory.appendingPathComponent(name, isDirectory: false))
            })
        }.value
        guard !Task.isCancelled else { return false }
        let ids = allIDs.filter { id in
            let original = OriginalArtwork.storageID(id)
            let filename = serverID.map { DownloadService.coverStorageName(for: original, serverId: $0) } ?? original
            return !prepared.contains(filename)
        }
        state.total = ids.count
        state.completed = 0
        state.failed = 0
        state.alreadyPrepared = allIDs.count - ids.count
        state.isResolvingInventory = false
        if state.alreadyPrepared > 0 {
            Logger.artworkCache.notice(
                "[COVER-PRELOAD] \(self.state.alreadyPrepared, privacy: .public) covers already prepared — \(ids.count, privacy: .public) to download"
            )
        }
        // Announced only when there is work: a resume that finds every cover on disk must not start a
        // Live Activity or take over the screen for a no-op.
        if !ids.isEmpty {
            state.isDownloading = true
            state.isComplete = false
            state.verifiedUniqueCount = nil
            snapshotStore.finishedFullPass = false
            reportPreparation?(LibraryPreparationProgress(phase: .covers, coversCompleted: state.availableCompleted, coversTotal: state.libraryTotal))
        }
        if let coversDirectory {
            while playerState?.playbackState.isAwaitingAudio == true, !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { break }
            }
            await artworkImageCache.enqueueBackgroundOriginals(coverIDs: ids, directory: coversDirectory)
        }
        finishBackgroundSubmission()
        let expectedNames = Set(ids.map { id in
            let original = OriginalArtwork.storageID(id)
            return serverID.map { DownloadService.coverStorageName(for: original, serverId: $0) } ?? original
        })
        let inventoryMonitor = Task { @MainActor [weak self] in
            guard !expectedNames.isEmpty else { return }
            var scanner = ArtworkInventoryScanner(expectedNames: expectedNames)
            while !Task.isCancelled {
                guard let self, let directory = coversDirectory else { return }
                let previous = scanner
                let scan = Task.detached(priority: .utility) {
                    var next = previous
                    let verified = try next.scan(directory: directory) {
                        LumaBackgroundDownloads.isValidArtwork(at: $0)
                    }
                    return (next, verified)
                }
                let result = await withTaskCancellationHandler {
                    try? await scan.value
                } onCancel: {
                    scan.cancel()
                }
                guard !Task.isCancelled else { return }
                if let (next, verified) = result {
                    scanner = next
                    if verified.count > self.state.completed {
                        self.state.completed = verified.count
                        onProgress?(self.state.availableCompleted, self.state.libraryTotal, nil)
                        self.reportPreparation?(.init(phase: .covers, coversCompleted: self.state.availableCompleted,
                                                      coversTotal: self.state.libraryTotal))
                    }
                    if verified.count == expectedNames.count { return }
                }
                let interval: Duration = LumaPerformance.budget.artworkInventoryInterval
                do { try await Task.sleep(for: interval, tolerance: .milliseconds(250)) } catch { return }
            }
        }
        defer { inventoryMonitor.cancel() }
        // Observe progress with bounded workers. The iOS daemon already owns the inventory.
        await withTaskGroup(of: (String, Bool).self) { group in
            var next = 0
            var running = 0
            var observedCompletions = 0
            func enqueue(_ id: String) {
                group.addTask { @MainActor [artworkImageCache, coversDirectory] in
                    guard !Task.isCancelled else { return (id, false) }
                    let downloaded = await artworkImageCache.downloadOriginalAndCacheAsHero(
                        coverArtId: id, cacheHero: false, preparationDirectory: coversDirectory
                    )
                    guard downloaded, !Task.isCancelled else { return (id, false) }
                    return (id, true)
                }
            }
            while next < ids.count || running > 0 {
                guard !Task.isCancelled, !isResettingAccount,
                      artworkImageCache.allowsNetworkDownloads, serverState?.isCellularConnection != true else {
                    group.cancelAll()
                    break
                }
                let limit = PreparationDownloadPolicy.concurrency(
                    budget: LumaPerformance.budget,
                    isLimited: serverState?.isLimitedNetwork == true,
                    isPlaying: playerState?.playbackState == .playing
                )
                // Bulk artwork yields even on unmetered Wi-Fi: path cost says nothing
                // about a home server's uplink. Let existing transfers drain, then wait.
                let audioHasPriority = playerState?.playbackState.isAwaitingAudio == true
                while !audioHasPriority, next < ids.count, running < limit {
                    enqueue(ids[next])
                    next += 1
                    running += 1
                }
                if running == 0, audioHasPriority {
                    do { try await Task.sleep(for: .milliseconds(250)) } catch { break }
                    continue
                }
                guard let (id, success) = await group.next() else { break }
                running -= 1
                activeCoverArtId = id
                observedCompletions += 1
                state.completed = max(state.completed, observedCompletions)
                if !success { state.failed += 1 }
                onProgress?(state.availableCompleted, state.libraryTotal, id)
                reportPreparation?(.init(phase: .covers, coversCompleted: state.availableCompleted,
                                         coversTotal: state.libraryTotal, activeCoverArtId: id))
            }
        }
        guard !Task.isCancelled, !isResettingAccount,
              artworkImageCache.allowsNetworkDownloads, serverState?.isCellularConnection != true else { return false }
        // The workers have drained. Palette analysis no longer needs a directory monitor.
        inventoryMonitor.cancel()
        // Disk is authoritative even if an observer saw a transient error while a daemon
        // retry subsequently installed the image. Never carry that stale failure into relaunch.
        if let directory = coversDirectory {
            let validCount = await Task.detached(priority: .utility) {
                ids.filter { id in
                    let original = OriginalArtwork.storageID(id)
                    let name = serverID.map { DownloadService.coverStorageName(for: original, serverId: $0) } ?? original
                    return LumaBackgroundDownloads.isValidArtwork(at: directory.appendingPathComponent(name, isDirectory: false))
                }.count
            }.value
            guard !Task.isCancelled, !isResettingAccount else { return false }
            state.failed = ids.count - validCount
        }
        Logger.artworkCache.info("[COVER-PRELOAD] completed \(self.state.completed, privacy: .public)/\(self.state.total, privacy: .public) album covers")
        lastPassEndedWithFailures = state.failed > 0
        if state.failed > 0 {
            state.errorMessage = String(localized: "Some album covers could not be downloaded. Please try again.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        }
        // Prepare missing palettes even for originals fetched on an earlier launch.
        // One utility analysis at a time; resource limits pace work rather than skip it.
        guard state.failed == 0 else { return false }
        state.isDownloading = false
        await prepareAppleAlbumColors(albums, serverID: serverID, revision: revision)
        guard !Task.isCancelled, !isResettingAccount, serverState?.activeServer?.id == serverID,
              serverState?.accountRevision == revision else { return false }
        // `prepareCachedThemes` already walked every album palette earlier in this
        // launch. When the inventory also needed no downloads, that earlier pass is
        // the authoritative one; repeating it here only repeats MainActor hashing,
        // palette mirroring and UserDefaults writes.
        let themesAlreadyPrepared = ids.isEmpty && themesPreparedThisLaunch
            && Set(themeIDs).isSubset(of: preparedThemeIDs)
        if themesAlreadyPrepared {
            state.isAnalyzingColors = false
            Logger.artworkCache.debug("[COVER-PRELOAD] palettes already prepared this launch; skipping redundant palette pass")
        } else {
            state.isAnalyzingColors = true
            state.colorsCompleted = 0
            state.colorsTotal = themeIDs.count
            let identities = await Task.detached(priority: .utility) {
                Dictionary(themeIDs.map { id in
                    let identity = directory.flatMap { directory in
                        let name = serverID.map { DownloadService.coverStorageName(for: OriginalArtwork.storageID(id), serverId: $0) }
                            ?? OriginalArtwork.storageID(id)
                        return ArtworkContentStore.fileIdentity(directory.appendingPathComponent(name, isDirectory: false))
                    } ?? ArtworkIdentity.key(id)
                    return (id, identity)
                }, uniquingKeysWith: { first, _ in first })
            }.value
            var paletteSources: [String: String] = [:]
            var colorFailures = 0
            let progressStride = max(1, themeIDs.count / 100)
            for (index, id) in themeIDs.enumerated() {
                guard !Task.isCancelled, !isResettingAccount, serverState?.activeServer?.id == serverID else { return false }
                let identity = identities[id] ?? ArtworkIdentity.key(id)
                if let source = paletteSources[identity], let palette = artworkImageCache.preparedPalette(for: source) {
                    artworkImageCache.storePreparedPalette(palette, for: id)
                    dominantColorExtractor?.storePreparedBackground(palette.packedBackground, for: id, scope: serverID?.uuidString)
                } else if await Self.prepareTheme(for: id, artworkImageCache: artworkImageCache,
                                                  dominantColorExtractor: dominantColorExtractor,
                                                  originalURL: directory.map { directory in
                                                      let name = serverID.map { DownloadService.coverStorageName(for: OriginalArtwork.storageID(id), serverId: $0) } ?? OriginalArtwork.storageID(id)
                                                      return directory.appendingPathComponent(name, isDirectory: false)
                                                  },
                                                  scope: serverID) {
                    paletteSources[identity] = id
                } else {
                    colorFailures += 1
                }
                if (index + 1) % progressStride == 0 || index == themeIDs.count - 1 {
                    state.colorsCompleted = index + 1
                }
                if index.isMultiple(of: 8) { await Task.yield() }
            }
            state.isAnalyzingColors = false
            Logger.artworkCache.info("[COVER-PRELOAD] palettes prepared \(self.state.colorsCompleted - colorFailures, privacy: .public)/\(self.state.colorsTotal, privacy: .public); failed \(colorFailures, privacy: .public)")
            guard colorFailures == 0 else {
                state.errorMessage = String(localized: "Some cover colors could not be prepared. Please try again.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                return false
            }
            // Album navigation occasionally knows only the album id. Mirror the prepared
            // cover palette under that stable key so its very first detail frame is themed.
            for (index, album) in albums.enumerated() {
                guard let cover = album.coverArt?.trimmingCharacters(in: .whitespacesAndNewlines),
                      let palette = artworkImageCache.preparedPalette(for: cover) else { continue }
                artworkImageCache.storePreparedPalette(palette, for: album.id)
                dominantColorExtractor?.storePreparedBackground(palette.packedBackground, for: album.id, scope: serverID?.uuidString)
                if index.isMultiple(of: 128) { await Task.yield() }
            }
            // Persist cover-id and album-id lookups before the preparation UI advances.
            await dominantColorExtractor?.persistPreparedBackgrounds()
            await ColorCache.persistPreparedPalettes()
        }
        let succeeded = !Task.isCancelled && state.failed == 0 && state.completed == state.total
        if succeeded, let directory = coversDirectory, let serverID {
            let inventory = await Task.detached(priority: .utility) {
                try? ArtworkCompletionInventory.save(ids: allIDs, directory: directory, serverID: serverID)
            }.value
            guard !Task.isCancelled, !isResettingAccount, serverState?.activeServer?.id == serverID else { return false }
            guard let inventory else {
                state.errorMessage = String(localized: "Could not save cover preparation progress. Check available storage and try again.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                Logger.artworkCache.error("[COVER-PRELOAD] could not persist the validated completion inventory")
                return false
            }
            state.verifiedUniqueCount = inventory.uniqueCount
        }
        return succeeded
    }

    func localOriginalURLs(for ids: [String], directory: URL?, serverID: UUID?) async -> [String: URL] {
        guard let directory, !ids.isEmpty else { return [:] }
        let worker = Task.detached(priority: .utility) { () -> [String: URL] in
            guard !Task.isCancelled else { return [:] }
            let names = Set((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
            guard !names.isEmpty else { return [:] }
            var urls: [String: URL] = [:]
            urls.reserveCapacity(ids.count)
            for id in ids {
                guard !Task.isCancelled else { return [:] }
                let original = OriginalArtwork.storageID(id)
                let sharedName = serverID.map {
                    DownloadService.coverStorageName(for: original, serverId: $0)
                } ?? original
                if names.contains(sharedName) {
                    urls[id] = directory.appendingPathComponent(sharedName, isDirectory: false)
                    continue
                }
                if let serverID {
                    let legacyName = DownloadService.legacyCoverStorageName(for: original, serverId: serverID)
                    if names.contains(legacyName) {
                        urls[id] = directory.appendingPathComponent(legacyName, isDirectory: false)
                    }
                }
            }
            return urls
        }
        return await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
    }
}
