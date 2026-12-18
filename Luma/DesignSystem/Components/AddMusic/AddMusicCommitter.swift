// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftData
import SwiftSonic
import OSLog

/// Log channel for the add-music screens' load failures.

// MARK: - Commit (atomic replace + R1 comment guard + first-track derivation)

/// The one commit path behind every add-music entry point (the iOS edit "+", the iOS detail screen
/// and macOS). It replaces the playlist's whole track list in a single call (current tracks followed
/// by the picks), then re-sends a non-empty comment because that replace drops it (the R1 guard),
/// and finally handles the first-track colour: when a playlist with a gradient cover in the neutral
/// default colour receives its first track, the colour is derived from that track through
/// `PlaylistGradientResolver`, the same hook the cover re-pick uses, so derivation and caching never
/// diverge. The gradient's shape and the user-pick flag are kept, and later adds never derive again
/// because the resolved colour is frozen in the cover store.
@MainActor
enum AddMusicCommitter {
    static func commit(
        addedSongs picks: [DisplayableSong], playlistId: String, serverId: UUID,
        existingTrackIds currentIds: [String], currentComment comment: String, playlistName: String? = nil,
        container app: AppContainer, colorExtractor extractor: DominantColorExtractor
    ) async {
        guard let leadingSong = picks.first else { return }

        // One full-list replace, the same primitive reorder and multi-remove use. The picker never
        // offers songs already in the playlist, so appending the picks cannot create duplicates.
        let replacementOrder = currentIds + picks.map(\.id)
        do {
            try await app.playlistService.reorderTracks(playlistId: playlistId, orderedSongIds: replacementOrder)
        } catch {
            Logger.playlist.error("[ADD-MUSIC] atomic replace failed: \(error.logSummary, privacy: .public)")
            app.toastService.showError("Couldn’t add to the playlist.")
            return
        }

        await restoreComment(comment, playlistId: playlistId, container: app)

        await Self.deriveFirstTrackCoverIfNeeded(
            wasEmpty: currentIds.isEmpty,
            firstSong: leadingSong,
            playlistId: playlistId,
            serverId: serverId,
            title: playlistName,
            container: app,
            colorExtractor: extractor
        )
    }

    /// The R1 guard: the replace does not carry the comment, so a non-empty one is sent again
    /// afterwards. The name is left out on purpose, which leaves it unchanged.
    private static func restoreComment(_ comment: String, playlistId: String, container: AppContainer) async {
        let cleaned = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        try? await container.playlistService.updateDescription(id: playlistId, description: cleaned)
    }

    /// The first-track colour derivation, shared by `commit` and by EditPlaylistSheet's own commit
    /// (its "+" appends locally and Done persists). It runs only when the playlist was empty and the
    /// cover is a gradient spec still in the neutral default colour, which an empty playlist always
    /// has since there was no track to derive from. Photo covers carry no spec and are skipped. It
    /// goes through the same PlaylistGradientResolver hook as the re-pick, keeping caching and the
    /// neutral fallback consistent.
    static func deriveFirstTrackCoverIfNeeded(
        wasEmpty: Bool, firstSong: DisplayableSong?, playlistId: String, serverId: UUID,
        title: String? = nil, container app: AppContainer, colorExtractor extractor: DominantColorExtractor
    ) async {
        guard wasEmpty, let seedArtworkId = firstSong?.coverArtId else { return }
        let coverStore = PlaylistCoverStore(modelContainer: app.modelContainer)
        // Only the system default colour is replaced; a colour picked in the cover carousel stays.
        guard let savedChoice = coverStore.choice(playlistId: playlistId, serverId: serverId),
              let gradient = savedChoice.spec, gradient == .neutral(shape: gradient.shape) else { return }

        let resolvedGradient = await PlaylistGradientResolver.resolve(
            form: gradient.shape,
            firstTrackCoverArtId: seedArtworkId,
            artworkImageCache: app.artworkImageCache,
            colorExtractor: extractor,
            serverID: serverId
        )
        let coverManager = makeCoverManager(for: app, extractor: extractor)
        _ = await coverManager.applyGradientCover(resolvedGradient, playlistId: playlistId, title: title)
        // Carry the existing user-pick flag over, so the store's overwrite guard accepts the derived save.
        coverStore.save(resolvedGradient, playlistId: playlistId, serverId: serverId, isUserPicked: savedChoice.isUserPicked)
    }

    private static func makeCoverManager(for app: AppContainer, extractor: DominantColorExtractor) -> PlaylistCoverManager {
        PlaylistCoverManager(
            serverState: app.serverState,
            serverService: app.serverService,
            downloadService: app.downloadService,
            artworkImageCache: app.artworkImageCache,
            colorExtractor: extractor
        )
    }
}
