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

@MainActor
@Observable
final class AlbumCoverPreloadState {
    /// True while a download pass is running.
    var isDownloading = false
    /// Inventory discovery precedes a meaningful percentage; show an indeterminate loader.
    var isResolvingInventory = false
    var isLookingUpAppleColors = false
    var isAnalyzingColors = false
    var colorsCompleted = 0
    var colorsTotal = 0
    var colorPreparationTitle: String? {
        if isLookingUpAppleColors {
            return String(localized: "Looking up Apple Music album colors…", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        }
        if isAnalyzingColors {
            return String(localized: "Analyzing cover colors…", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        }
        return nil
    }
    /// Covers this pass still has to fetch; retained for work scheduling and diagnostics.
    var total = 0
    /// Number of covers already fetched (success or failure) in the current pass.
    var completed = 0
    /// Covers a previous pass had already written, so this pass had nothing to fetch for them.
    var alreadyPrepared = 0
    var failed = 0
    /// True after the requested preparation pass has finished.
    var isComplete = false
    var errorMessage: String?
    var verifiedUniqueCount: Int?
    /// Disk-backed progress across passes, including files saved before app termination.
    var availableCompleted: Int { isComplete ? (verifiedUniqueCount ?? alreadyPrepared + max(0, completed - failed)) : alreadyPrepared + max(0, completed - failed) }
    var libraryTotal: Int { isComplete ? (verifiedUniqueCount ?? alreadyPrepared + total) : alreadyPrepared + total }
    var fraction: Double {
        guard libraryTotal > 0 else { return isComplete ? 1 : 0 }
        return min(1, max(0, Double(availableCompleted) / Double(libraryTotal)))
    }
}

/// Downloads full-resolution (1200 px hero tier) cover art for every album in the library so
/// the app renders artwork at its highest quality without per-view network round-trips.
///
/// Each cover is fetched without a resize parameter through ``ArtworkImageCache`` and persisted
/// verbatim to `{coverArtId}@original-v1`. Bounded UI decodes resolve that original before derivatives.
///
/// Change detection stores a snapshot of `albumId → coverArtId`; on launch and on album-page
/// access the latest library is reconciled and any album whose cover id changed is re-downloaded.
@MainActor
@Observable
final class AlbumCoverPreloadService {
    let state = AlbumCoverPreloadState()

    let libraryService: any LibraryServiceProtocol

    let songCoverProvider: (@MainActor () async throws -> [String: String])?

    let artworkImageCache: ArtworkImageCache

    let dominantColorExtractor: DominantColorExtractor?

    let playerState: PlayerState?

    let serverState: ServerState?

    let snapshotStore = AlbumCoverSnapshotStore()

    var reconcileTask: Task<Void, Never>?

    var activePass = false

    var lastPassEndedWithFailures = false

    var isPreparingCachedThemes = false

    var themesPreparedThisLaunch = false

    var preparedThemeIDs: Set<String> = []

    var inventoryServerID: UUID?

    var downloadTask: Task<Void, Never>?

    var activeCoverArtId: String?

    var submissionTask: UIBackgroundTaskIdentifier = .invalid

    var requestBackgroundContinuation: (@MainActor () -> Void)?

    var isDeferred = false

    var reportPreparation: (@MainActor (LibraryPreparationProgress) -> Void)?

    var isResettingAccount = false

    init(
        libraryService: any LibraryServiceProtocol,
        artworkImageCache: ArtworkImageCache,
        dominantColorExtractor: DominantColorExtractor? = nil,
        playerState: PlayerState? = nil,
        serverState: ServerState? = nil,
        coversDirectory: URL? = nil,
        songCoverProvider: (@MainActor () async throws -> [String: String])? = nil
    ) {
        self.libraryService = libraryService
        self.songCoverProvider = songCoverProvider
        self.artworkImageCache = artworkImageCache
        self.dominantColorExtractor = dominantColorExtractor
        self.playerState = playerState
        self.serverState = serverState
        self.coversDirectory = coversDirectory
        // A persisted pass is not proof that its files survived eviction or deletion.
        state.isComplete = false
    }

    let coversDirectory: URL?

    struct AnalysisKey: Hashable {
        let cache: ObjectIdentifier
        let token: String
        let original: URL?
    }

    static var analyses: [AnalysisKey: Task<ArtworkPalette?, Never>] = [:]
}

/// Network transfers need neither foreground animation budget nor full-size image decoding.
nonisolated enum PreparationDownloadPolicy {
    static func concurrency(budget: PerformanceBudget, isLimited: Bool, isPlaying: Bool) -> Int {
        if budget.thermalPressure >= .serious || budget.isMemoryPressured || (isPlaying && isLimited) { return 1 }
        if budget.isLowPowerMode || budget.thermalPressure == .fair || isLimited || isPlaying { return 2 }
        return 4
    }
}

/// Full-library original artwork is optional. Visible covers still load on demand.
nonisolated enum BulkArtworkPreference {
    static let key = "luma.artwork.autoDownloadFullLibrary"
    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: key) }
}
