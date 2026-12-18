// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic
import SwiftData
import AppIntents
import OSLog
import UIKit

extension ArtistDetailView {
    var applePortrait: ApplePortrait? {
        guard let portrait = loadedApplePortrait,
              let server = container?.serverState,
              (try? server.requestIdentity(for: portrait.account.serverID)) == portrait.account,
              portrait.artistID == "\(portrait.account.serverID.uuidString)|\(artist.id)",
              portrait.musicBrainzID == appleArtistMusicBrainzID else { return nil }
        return portrait
    }

    var appleArtistArtwork: LoadedAppleArtwork? { applePortrait?.image }

    var artistMotionSelection: MotionArtworkSelection? {
        applePortrait?.catalog.map { .artist($0, wide: usesWideApplePortrait) }
    }

    var artistMotionAllowsNetwork: Bool {
        guard let server = container?.serverState else { return false }
        return server.isOnline && !server.isNetworkConstrained
    }

    var visiblePortrait: PlatformImage? { appleArtistArtwork?.image ?? sharpPortrait }

    // MARK: Theming — cover extract → refined Apple Music atmosphere.
    var atmosphere: AlbumAtmosphere {
        if artistMotionAllowsNetwork, let firstVideoColor, firstVideoColor.selection == artistMotionSelection {
            return .from(appleBackground: Color(albumRGB: firstVideoColor.color), appleTextColors: [],
                         increaseContrast: colorSchemeContrast == .increased)
        }
        return AlbumAtmosphere.from(
            dominantColor: appleArtistArtwork?.resource.frame.background.map { Color(appleColor: $0) }
                ?? portrait?.color ?? portraitPlaceholderColor ?? .clear,
            appearance: AlbumAtmosphere.appearance(
                colorScheme: colorScheme,
                increaseContrast: colorSchemeContrast == .increased
            )
        )
    }

    var portraitKey: String {
        let token = container?.artworkImageCache.palettePreparationToken(for: heroArtworkID) ?? heroArtworkID
        return "\(artist.id)#\(coverVersion)#\(token)"
    }

    var navigationScheme: ColorScheme? {
        if usesWideIPadProfile { return colorScheme }
        guard !collapsed, appleArtistArtwork == nil, let portrait else { return atmosphere.preferredColorScheme }
        return LumaColors.prefersLightControl(on: portrait.navigationColor) ? .dark : .light
    }

    var pageBackground: Color {
        if usesWideIPadProfile { return plainPageBackground }
        return atmosphere.isThemed ? atmosphere.pageColor : plainPageBackground
    }

    var artworkPlaceholderTint: Color { pageBackground.blended(with: heroInk, amount: 0.12) }

    var heroInk: Color { usesWideIPadProfile ? .primary : atmosphere.contentColor }

    var heroSecondaryInk: Color {
        if usesWideIPadProfile { return .secondary }
        let muted = heroInk.blended(with: pageBackground, amount: 0.24)
        let minimum = colorSchemeContrast == .increased ? 7.0 : 4.5
        return LumaColors.meetsContrast(muted, on: pageBackground, minimum: minimum) ? muted : heroInk
    }

    private var plainPageBackground: Color {
        Color(uiColor: .systemBackground)
    }

    /// The artist photo (server artist cover) drives the hero; falls back to the latest release's cover, then
    /// the artist id (placeholder glyph).
    var heroArtworkID: String {
        let artistCovers = [artistModel?.artist?.coverArt, artist.coverArt]
        if let photo = artistCovers.lazy.compactMap({ $0 }).first(where: { !$0.isEmpty }) { return photo }
        return newestReleaseArtworkID ?? artist.id
    }

    /// Cover of the most recent release (max year) — hero fallback + the featured release (Gate 2).
    var newestReleaseArtworkID: String? {
        artistModel.flatMap { newestRelease($0) }?.coverArt
    }

    func loadPortrait(key: String, coverID: String) async {
        guard let cache = container?.artworkImageCache, !Task.isCancelled, key == portraitKey else { return }
        if portraitCoverID != coverID {
            portraitCoverID = coverID
            portrait = nil
            sharpPortrait = nil
            portraitPlaceholderColor = newestReleaseArtworkID.flatMap { cache.preparedPalette(for: $0)?.background }
        }
        if usesWideIPadProfile {
            let image = await cache.loadVisibleArtwork(coverArtId: coverID, tier: .hero)
            guard !Task.isCancelled, key == portraitKey else { return }
            sharpPortrait = image
            return
        }
        if let prepared = Self.portraitCache.object(forKey: key as NSString) { portrait = prepared }
        if let prepared = cache.preparedPalette(for: coverID) { portraitPlaceholderColor = prepared.background }
        if let cached = cache.cachedImage(for: coverID, tier: .hero) {
            sharpPortrait = cached
        } else if portrait == nil, cache.preparedPalette(for: coverID) == nil,
                  let thumbnail = await cache.load(coverArtId: coverID, tier: .thumb) {
            let palette = await Task.detached(priority: .utility) {
                AlbumColorAnalyzer.generateArtworkPalette(from: thumbnail, bottomStrip: false)
            }.value
            guard !Task.isCancelled, key == portraitKey else { return }
            if let palette { portraitPlaceholderColor = palette.background }
        }
        let image = await cache.loadVisibleArtwork(coverArtId: coverID, tier: .hero)
        guard !Task.isCancelled, key == portraitKey, let image else { return }
        sharpPortrait = image
        guard Self.portraitCache.object(forKey: key as NSString) == nil else { return }
        let result = await Task.detached(priority: .utility) { AlbumColorAnalyzer.artistPortrait(from: image) }.value
        guard !Task.isCancelled, key == portraitKey, let result else { return }
        Self.portraitCache.setObject(result, forKey: key as NSString)
        withAnimation(reduceMotion ? nil : LumaAnimation.theme) { portrait = result }
    }
}
