// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import SwiftData
import WidgetKit
import CoreSpotlight
import AppIntents

extension AppContainer {
    /// Undoes a sign-in whose privacy notice was declined. Removes that account's
    /// saved sign-in only; no file on this device is deleted.
    func cancelSignIn(accountID: UUID) async {
        await playerService.stop()
        await quickConnectCoordinator.cancel(clearState: true)
        libraryIndexService.clear()
        try? await serverService.removeServer(id: accountID)
        await libraryService.invalidateClientCache()
        await playlistService.invalidateClientCache()
        await radioService.invalidateClientCache()
    }

    /// Removes this installation's server accounts and local media, never remote
    /// library contents or the CloudKit-backed listening/session stores.
    func logOutAndClearLocalData() async throws {
        guard !serverState.isSigningOut else { return }
        serverState.isSigningOut = true
        defer {
            albumCoverPreloadService.finishAccountReset()
            serverState.isSigningOut = false
        }

        await playerService.stop()
        await quickConnectCoordinator.cancel(clearState: true)
        try await sessionService.clearLocalQueues()
        fullPlayerViewModel.resetTheme()
        libraryIndexService.clear()
        // Remove all saved server credentials so another account cannot expose
        // the previous account's local content after logout.
        let context = ModelContext(modelContainer)
        let serverIDs = try context.fetch(FetchDescriptor<ServerConfig>()).map(\.id)
        for id in serverIDs {
            libraryIndexService.clearAtmosSelections(serverId: id)
            try await serverService.removeServer(id: id)
        }
        await libraryService.invalidateClientCache()
        await playlistService.invalidateClientCache()
        await radioService.invalidateClientCache()
        if let downloads = downloadService as? DownloadService {
            await downloads.cancelAllDownloads()
        }
        try await albumCoverPreloadService.suspendForAccountReset()

        for category in StorageCategorySnapshot.Kind.allCases {
            await storageManagementService.clear(category)
        }
        _ = await downloadService.garbageCollectOrphanedCovers(referencedIds: [])
        await personalMixService.clearCache()
        ColorCache.clear()
        URLCache.shared.removeAllCachedResponses()

        try LocalAccountDataCleanup.clearRecords(in: modelContainer)
        // The snapshot outlives the rows; without this the next account would inherit these stars.
        favoriteStore.reset()
        try LocalAccountDataCleanup.clearMediaFiles()
        try await widgetSyncService.clearForLogout()

        if #available(iOS 27.0, macOS 27.0, *) {
            try? await RelevantEntities.shared.removeAllEntities()
            try await LumaNativeSearch.shared.clear()
            try await SiriDonations.clear()
        }

        // Keep first-run completion so signing out returns to the tab shell.
        UserDefaults.standard.removeObject(forKey: "luma.onboarding.pendingWelcome")
        serverState.needsCredentialReentry = false
        serverState.needsSubsonicVerification = false
    }
}

@MainActor
enum LocalAccountDataCleanup {
    static func clearRecords(in container: ModelContainer) throws {
        // Only pass the local-only main store, NOT listeningModelContainer.
        let context = ModelContext(container)
        try context.delete(model: FavoriteRecord.self)
        try context.delete(model: PinnedItem.self)
        try context.delete(model: SearchHistoryEntry.self)
        try context.delete(model: QueueSnapshot.self)
        try context.delete(model: PlaylistCoverChoice.self)
        try context.delete(model: CachedLyrics.self)
        try context.delete(model: CachedTrack.self)
        try context.delete(model: DownloadedTrack.self)
        try context.delete(model: DownloadedAlbum.self)
        try context.delete(model: DownloadedPlaylist.self)
        try context.delete(model: LibraryMetadataSong.self)
        // Legacy copies in the local store, not their CloudKit counterparts.
        try context.delete(model: PlaybackEvent.self)
        try context.delete(model: PlaybackSession.self)
        try context.save()
    }

    static func clearMediaFiles() throws {
        let manager = FileManager.default
        let documents = try manager.url(for: .documentDirectory, in: .userDomainMask,
                                        appropriateFor: nil, create: false)
        // Explicit app-owned media folders; never delete Documents or a store root.
        for name in ["audio", "downloads", "coverarts"] {
            let directory = documents.appendingPathComponent("app.luma/\(name)", isDirectory: true)
            if manager.fileExists(atPath: directory.path) {
                try manager.removeItem(at: directory)
            }
        }
    }
}
