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
    func reconcileChangedCovers() {
        guard BulkArtworkPreference.isEnabled else { return }
        guard artworkImageCache.allowsNetworkDownloads, serverState?.isCellularConnection != true else { return }
        guard reconcileTask == nil, !isResettingAccount else { return }
        reconcileTask = Task { [weak self] in
            defer { self?.reconcileTask = nil }
            guard let self else { return }
            guard !self.activePass, !Task.isCancelled else { return }
            self.beginPass()
            defer { self.endPass() }
            await self.restoreCompletedInventory()
            guard let albumsList = try? await self.libraryService.allAlbums() else { return }
            guard !Task.isCancelled else { return }
            let songCovers: [String: String]
            do { songCovers = try await self.songCoverProvider?() ?? [:] }
            catch { return }
            guard !Task.isCancelled else { return }
            let current = Self.snapshot(from: albumsList).merging(songCovers) { _, song in song }
            // IDs only detect metadata changes. Files may have been evicted, deleted or
            // damaged without any ID changing. Reconcile the complete disk inventory;
            // downloadCovers still schedules only missing/invalid originals.
            let succeeded = await self.runCoverPass(albums: albumsList, additionalCoverIDs: Array(songCovers.values))
            if succeeded { self.snapshotStore.snapshot = current }
            self.state.isComplete = succeeded
            self.snapshotStore.finishedFullPass = succeeded
        }
    }

    func restoreCompletedInventory() async {
        guard !isResettingAccount, let directory = coversDirectory,
              let serverID = serverState?.activeServer?.id else { return }
        if inventoryServerID != serverID {
            state.isComplete = false
            state.verifiedUniqueCount = nil
            inventoryServerID = serverID
        }
        guard !state.isDownloading, !state.isLookingUpAppleColors, !state.isAnalyzingColors else { return }
        let record = await Task.detached(priority: .utility) {
            ArtworkCompletionInventory.load(directory: directory, serverID: serverID)
        }.value
        guard !Task.isCancelled, !isResettingAccount, !state.isDownloading, !state.isLookingUpAppleColors, !state.isAnalyzingColors,
              serverState?.activeServer?.id == serverID else { return }
        guard let record else { return }
        state.alreadyPrepared = record.files.count
        state.total = 0
        state.completed = 0
        state.failed = 0
        state.verifiedUniqueCount = record.uniqueCount
        state.isComplete = true
        state.isDownloading = false
        state.errorMessage = nil
        // Finish the shared progress/Live Activity as well as the local cover state.
        reportPreparation?(.init(phase: .complete, coversCompleted: record.uniqueCount, coversTotal: record.uniqueCount))
    }

    func resetBookkeeping() {
        lastPassEndedWithFailures = false
        snapshotStore.clear()
        if let directory = coversDirectory, let serverID = serverState?.activeServer?.id {
            ArtworkCompletionInventory.clear(directory: directory, serverID: serverID)
        }
        state.verifiedUniqueCount = nil
        state.isAnalyzingColors = false
        themesPreparedThisLaunch = false
        preparedThemeIDs.removeAll()
        state.colorsCompleted = 0
        state.colorsTotal = 0
        state.isComplete = false
        state.total = 0
        state.completed = 0
        state.alreadyPrepared = 0
        state.failed = 0
    }

    func pauseAutomaticDownloads() {
        downloadTask?.cancel()
        reconcileTask?.cancel()
    }

    func resumeArtworkAfterNetworkChange() {
        guard artworkImageCache.allowsNetworkDownloads, serverState?.isCellularConnection != true else { return }
        let wifiMessage = String(localized: "Connect to Wi-Fi to download artwork.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        if state.errorMessage == wifiMessage || state.errorMessage == URLError(.notConnectedToInternet).localizedDescription {
            state.errorMessage = nil
        }
        reconcileChangedCovers()
    }

    func preparedCoverArtId(forAlbumId albumId: String?) -> String? {
        guard let albumId else { return nil }
        return snapshotStore.snapshot?[albumId]
    }

    func suspendForAccountReset() async throws {
        isResettingAccount = true
        downloadTask?.cancel()
        reconcileTask?.cancel()
        await LumaBackgroundDownloads.artwork.cancelAll()
        while activePass {
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    func finishAccountReset() {
        resetBookkeeping()
        isResettingAccount = false
        isDeferred = false
    }

    static func snapshot(from albums: [AlbumID3]) -> [String: String] {
        var result: [String: String] = [:]
        for album in albums {
            if let cover = album.coverArt?.trimmingCharacters(in: .whitespacesAndNewlines), !cover.isEmpty {
                result[album.id] = cover
            }
        }
        return result
    }
}
