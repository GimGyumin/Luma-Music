// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic
import OSLog

/// Puts a new playlist cover in place, whether it is a generated gradient or a photo:
/// 1. the cover becomes a square JPEG (rendered for gradients);
/// 2. that JPEG is written to the on-device artwork cache under the tier keys `CoverArtView` loads, so the
///    detail page and every card show it on any server type;
/// 3. the JPEG is uploaded to the server when it accepts covers (Jellyfin without a password, Navidrome),
///    which is what other devices see.
///
/// When the upload isn't possible (another server type, or offline) the error is logged and ignored: this
/// device still shows the new cover from its cache, other devices keep the server's cover.
@MainActor
struct PlaylistCoverManager {
    private let serverState: ServerState
    private let serverService: any ServerServiceProtocol
    private let downloadService: any DownloadServiceProtocol
    private let artworkImageCache: ArtworkImageCache
    /// The same extractor the playlist page themes from. A replaced cover must drop its
    /// cached dominant as well as its pixels, or the page keeps the previous tint.
    private let colorExtractor: DominantColorExtractor?

    /// `UserDefaults` counter that every `CoverArtView` watches through `@AppStorage`.
    private static let coverVersionKey = "coverArtUploadVersion"
    /// Tiers written to the cache; `CoverArtView` only ever loads `{id}@{tier}`.
    private static let cachedTiers: [ArtworkTier] = ArtworkTier.allCases

    init(
        serverState: ServerState,
        serverService: any ServerServiceProtocol,
        downloadService: any DownloadServiceProtocol,
        artworkImageCache: ArtworkImageCache,
        colorExtractor: DominantColorExtractor? = nil
    ) {
        self.serverState = serverState
        self.serverService = serverService
        self.downloadService = downloadService
        self.artworkImageCache = artworkImageCache
        self.colorExtractor = colorExtractor
    }

    /// Renders `spec` (with `title`) to a JPEG and applies it like any other image cover.
    /// Returns the JPEG, or `nil` when rendering produced nothing.
    @discardableResult
    func applyGradientCover(_ spec: PlaylistGradientSpec, playlistId: String, title: String? = nil) async -> Data? {
        let rendered = PlaylistGradientRenderer.jpegData(for: spec, title: title)
        guard let rendered else {
            Logger.playlist.warning("PlaylistCoverManager: gradient render produced no data")
            return nil
        }
        await applyImageCover(rendered, playlistId: playlistId)
        return rendered
    }

    /// Stores a JPEG cover on this device, then tries to upload it to the server.
    func applyImageCover(_ jpegData: Data, playlistId: String) async {
        await storeOnDevice(jpegData, playlistId: playlistId)
        await uploadToServer(jpegData, playlistId: playlistId)
    }

    private func storeOnDevice(_ data: Data, playlistId: String) async {
        // Clear the old cover before writing: invalidation deletes the tier files on disk and the in-memory
        // copies, so doing it afterwards would erase the new files. The colour cache goes too, so the page
        // tint follows the new cover.
        colorExtractor?.invalidate(for: playlistId)
        await artworkImageCache.invalidate(for: playlistId)

        for tier in Self.cachedTiers {
            let encoded = await Task.detached(priority: .utility) {
                ArtworkImageCache.jpegDataForTier(from: data, tier: tier)
            }.value
            guard let encoded else { continue }
            await downloadService.persistCover(encoded, forId: "\(playlistId)@\(tier.rawValue)")
        }

        // Every cover change, from either the editor or the first-track path, comes through here, so this is
        // the one place that tells all `CoverArtView`s to reload.
        Self.bumpCoverVersion()
    }

    private static func bumpCoverVersion() {
        let defaults = UserDefaults.standard
        let next = defaults.integer(forKey: coverVersionKey) + 1
        defaults.set(next, forKey: coverVersionKey)
    }

    private func uploadToServer(_ jpegData: Data, playlistId: String) async {
        guard let server = serverState.activeServer,
              let baseURL = URL(string: server.baseURL) else { return }
        do {
            let credentials = try await serverService.activeCredentials()
            let uploadedToJellyfin = try await JellyfinPlaylistArtwork.uploadIfPasswordless(
                credentials: credentials, baseURL: baseURL, playlistID: playlistId, data: jpegData
            )
            if uploadedToJellyfin { return }

            let navidrome = NavidromeNativeAPI(transport: CustomHeadersTransport(headers: credentials.customHeaders))
            let token = try await navidrome.authenticate(
                baseURL: baseURL,
                username: server.username,
                password: credentials.password
            )
            try await navidrome.uploadPlaylistCover(
                baseURL: baseURL,
                token: token,
                playlistId: playlistId,
                imageData: jpegData,
                mimeType: "image/jpeg"
            )
            Logger.playlist.debug("PlaylistCoverManager: uploaded cover for \(playlistId, privacy: .public)")
        } catch {
            // The server can't take the cover (wrong type, offline); this device already shows it from the cache.
            Logger.playlist.warning("PlaylistCoverManager: cover upload skipped (local cache stands): \(error)")
        }
    }
}
