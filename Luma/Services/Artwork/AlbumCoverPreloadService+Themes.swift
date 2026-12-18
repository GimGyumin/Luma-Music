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
    func prepareCachedThemes(albumCovers: [String: String], catalogAlbums: [AlbumID3] = [], fillMissing: Bool = false) async {
        themesPreparedThisLaunch = false
        preparedThemeIDs.removeAll()
        let serverID = serverState?.activeServer?.id
        let revision = serverState?.accountRevision
        // Startup migration must not silently disappear behind an existing preload.
        while activePass, !Task.isCancelled, !isResettingAccount {
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            guard serverState?.activeServer?.id == serverID,
                  serverState?.accountRevision == revision else { return }
        }
        guard !isResettingAccount, !Task.isCancelled else { return }
        activePass = true
        isPreparingCachedThemes = true
        defer { activePass = false; isPreparingCachedThemes = false; state.isAnalyzingColors = false }
        await prepareAppleAlbumColors(catalogAlbums, serverID: serverID, revision: revision)
        guard !Task.isCancelled, !isResettingAccount, serverState?.activeServer?.id == serverID,
              serverState?.accountRevision == revision else { return }
        state.isAnalyzingColors = true
        let ids = ArtworkIdentity.distinct(Array(albumCovers.values))
        state.colorsCompleted = 0
        state.colorsTotal = ids.count
        // Resolve the prepared original files in one directory read instead of asking
        // CoreData/download bookkeeping for every cover. On a first preparation pass a
        // large library used to pay two store hops per album before any palette work.
        let localOriginalURLs = await localOriginalURLs(for: ids, directory: coversDirectory, serverID: serverID)
        var allPrepared = true
        let progressStride = max(1, ids.count / 100)
        for (index, id) in ids.enumerated() {
            guard !Task.isCancelled, !isResettingAccount,
                  serverState?.activeServer?.id == serverID,
                  serverState?.accountRevision == revision else { return }
            var prepared = await Self.prepareTheme(for: id, artworkImageCache: artworkImageCache,
                                                   dominantColorExtractor: dominantColorExtractor,
                                                   originalURL: localOriginalURLs[id],
                                                   scope: serverID)
            if !prepared, fillMissing, artworkImageCache.allowsNetworkDownloads,
               serverState?.isCellularConnection != true, LumaPerformance.allowsHeavyColorAnalysis {
                // Audio first: this pass can touch every album and must not share the
                // link while a song is starting or rebuffering.
                while playerState?.playbackState.isAwaitingAudio == true, !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(200))
                }
                // Only a small analysis image is needed, not a full-library hero download.
                _ = await artworkImageCache.load(coverArtId: id, tier: .thumb, allowNetwork: true)
                // While something plays, leave most of the link to the stream.
                if playerState?.playbackState == .playing { try? await Task.sleep(for: .milliseconds(150)) }
                guard !Task.isCancelled, serverState?.activeServer?.id == serverID,
                      serverState?.accountRevision == revision else { return }
                prepared = await Self.prepareTheme(for: id, artworkImageCache: artworkImageCache,
                                                   dominantColorExtractor: dominantColorExtractor,
                                                   originalURL: localOriginalURLs[id],
                                                   scope: serverID)
            }
            if !prepared { allPrepared = false }
            // Publishing every cover invalidated the preparation screen hundreds of
            // times for no visible change. 100 updates keep the bar smooth; yielding
            // lets scrolling, transport and the player keep the main actor.
            if (index + 1) % progressStride == 0 || index == ids.count - 1 {
                state.colorsCompleted = index + 1
            }
            if index.isMultiple(of: 8) { await Task.yield() }
        }
        guard !Task.isCancelled, serverState?.activeServer?.id == serverID,
              serverState?.accountRevision == revision else { return }
        for (index, entry) in albumCovers.enumerated() {
            let (albumID, coverID) = entry
            if let palette = artworkImageCache.preparedPalette(for: coverID) {
                artworkImageCache.storePreparedPalette(palette, for: albumID)
                dominantColorExtractor?.storePreparedBackground(palette.packedBackground, for: albumID, scope: serverID?.uuidString)
            }
            if index.isMultiple(of: 128) { await Task.yield() }
        }
        await dominantColorExtractor?.persistPreparedBackgrounds()
        await ColorCache.persistPreparedPalettes()
        themesPreparedThisLaunch = allPrepared
        preparedThemeIDs = allPrepared ? Set(ids) : []
    }

    func prepareAppleAlbumColors(_ albums: [AlbumID3], serverID: UUID?, revision: UInt64?) async {
        guard let serverID, let serverState else { return }
        let provider = AppleMusicArtworkProvider.albums
        defer { state.isLookingUpAppleColors = false }
        await AppleAlbumColorPreparation.prepare(albums: albums, serverID: serverID, storefront: provider.storefront) {
            !self.isResettingAccount && serverState.activeServer?.id == serverID && serverState.accountRevision == revision
                && serverState.isOnline && !serverState.usesCellularQuality && AppleArtworkNetworkAccess.isEnabled
        } lookup: { match, identity in
            _ = await provider.albumArtwork(match: match, localIdentity: identity, allowNetwork: true, storefrontOnly: true)
            // The same metadata pass reads the album's names in the app's language.
            await LocalizedTitles.shared.prioritize(albumID: identity.split(separator: "|", maxSplits: 1).last.map(String.init))
        } progress: { completed, total in
            self.state.isLookingUpAppleColors = true
            self.state.colorsCompleted = completed
            self.state.colorsTotal = total
        }
    }

    static func prepareTheme(
        for coverArtId: String,
        artworkImageCache: ArtworkImageCache,
        dominantColorExtractor: DominantColorExtractor?,
        originalURL: URL? = nil,
        allowNetwork: Bool = false,
        retryVisibleArtwork: Bool = false,
        scope: UUID? = nil
    ) async -> Bool {
        let token = artworkImageCache.palettePreparationToken(for: coverArtId)
        let palette: ArtworkPalette
        if let cached = artworkImageCache.preparedPalette(for: coverArtId),
           cached.edgeAnalysis?.isPreparedForCurrentPresentation == true,
           cached.isProvisional != true {
            palette = cached
        } else {
            let image: PlatformImage?
            if originalURL == nil, retryVisibleArtwork {
                image = await artworkImageCache.loadVisibleArtwork(coverArtId: coverArtId, tier: .thumb, allowNetwork: allowNetwork)
            } else if originalURL == nil {
                image = await artworkImageCache.load(coverArtId: coverArtId, tier: .thumb, allowNetwork: allowNetwork)
            } else { image = nil }
            guard !Task.isCancelled else { return false }
            guard image != nil || originalURL != nil, artworkImageCache.palettePreparationToken(for: coverArtId) == token else { return false }
            let key = AnalysisKey(cache: ObjectIdentifier(artworkImageCache), token: token, original: originalURL)
            let generated: ArtworkPalette?
            if let ready = artworkImageCache.preparedPalette(for: coverArtId),
               ready.edgeAnalysis?.isPreparedForCurrentPresentation == true, ready.isProvisional != true {
                generated = ready
            } else if let worker = analyses[key] {
                generated = await worker.value
            } else {
                let worker = Task.detached(priority: .utility) { () -> ArtworkPalette? in
                    if let image {
                        return AlbumColorAnalyzer.presentationPalette(from: image)
                    }
                    guard let originalURL,
                          let source = CGImageSourceCreateWithURL(originalURL as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                          let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                            kCGImageSourceCreateThumbnailFromImageAlways: true,
                            kCGImageSourceThumbnailMaxPixelSize: 240,
                            kCGImageSourceCreateThumbnailWithTransform: true,
                            kCGImageSourceShouldCacheImmediately: true
                          ] as CFDictionary) else { return nil }
                    return AlbumColorAnalyzer.presentationPalette(from: thumbnail)
                }
                analyses[key] = worker
                generated = await worker.value
                analyses[key] = nil
            }
            guard !Task.isCancelled, let generated,
                  artworkImageCache.palettePreparationToken(for: coverArtId) == token else { return false }
            palette = generated
            artworkImageCache.storePreparedPalette(palette, for: coverArtId)
            // Pace only new analysis. Warm-cache launches must not sleep once per album.
            if !LumaPerformance.allowsHeavyColorAnalysis {
                do { try await Task.sleep(for: .milliseconds(20)) } catch { return false }
            }
        }
        guard !Task.isCancelled, artworkImageCache.palettePreparationToken(for: coverArtId) == token else { return false }
        if let dominantColorExtractor {
            dominantColorExtractor.storePreparedBackground(
                palette.packedBackground,
                for: coverArtId,
                scope: scope?.uuidString
            )
        }
        return artworkImageCache.preparedPalette(for: coverArtId) != nil
    }
}
