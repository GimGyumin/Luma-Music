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

extension AlbumDetailContentView {
    var fallbackInkRequest: AlbumContentColorRequest? {
        guard nativeAlbumTheme == nil else { return nil }
        let canvas = atmosphere
        guard canvas.isThemed else { return nil }
        let localOriginal = dominantColor == .clear ? (artworkAnalysis?.background ?? canvas.sourceColor) : dominantColor
        let source = appleImmersiveArtwork?.resource.frame.background.map(Color.init(appleColor:))
            ?? localOriginal
        return .init(original: source, background: canvas.pageColor, shelfOpacity: canvas.isLight ? 0.045 : 0.20,
                     appearance: .init(isLight: colorScheme == .light, increaseContrast: colorSchemeContrast == .increased))
    }

    var appleArtworkRequest: AppleAlbumArtworkRequest? {
        guard AppleArtworkNetworkAccess.isEnabled, let vm = viewModel, let match = vm.appleArtworkMatch,
              let serverState = container?.serverState, let server = serverState.activeServer else { return nil }
        return .init(match: match, localIdentity: "\(server.id.uuidString)|\(albumId)",
                     accountRevision: serverState.accountRevision, force: forceImmersiveAlbums,
                     allowNetwork: serverState.isOnline && !serverState.isNetworkConstrained)
    }

    var activeAppleArtworkRequest: AppleAlbumArtworkRequest? {
        appleArtworkAppearance == .departed ? nil : appleArtworkRequest
    }

    var activeAppleThemeKey: AlbumThemeCache.Key? {
        guard let resolution = appleArtworkResolution, resolution.request == appleArtworkRequest else { return nil }
        return albumThemeKey(for: resolution)
    }

    func albumThemeKey(for resolution: AppleAlbumArtworkResolution) -> AlbumThemeCache.Key? {
        guard let palette = resolution.palette, let background = resolution.background else { return nil }
        let display = resolution.image?.resource
        return .init(albumIdentity: "\(resolution.request.localIdentity)|\(palette.storefront)|\(palette.catalogID)",
                     displayedArtwork: display?.kind.rawValue ?? AppleArtworkKind.albumStandard.rawValue,
                     paletteArtwork: palette.kind.rawValue,
                     displayedTemplate: display?.frame.template ?? albumCoverId,
                     paletteTemplate: palette.frame.template, artworkVersion: coverArtUploadVersion,
                     background: background,
                     appearance: .init(isLight: colorScheme == .light, increaseContrast: colorSchemeContrast == .increased,
                                       reduceTransparency: reduceAlbumTransparency, reduceMotion: reduceMotion,
                                       usesCatalogBackground: !albumFollowsAppearance && palette.kind == .albumStandard))
    }

    var localPaletteRequest: String? {
        guard appleArtworkAppearance != .departed else { return nil }
        if let request = appleArtworkRequest {
            guard appleArtworkResolution?.request == request,
                  appleArtworkResolution?.palette == nil else { return nil }
        } else if AppleArtworkNetworkAccess.isEnabled, container?.serverState.activeServer != nil, !albumContentVisible {
            return nil
        }
        return paletteIdentity
    }

    func resolveAppleImmersiveArtwork(_ request: AppleAlbumArtworkRequest) async {
        guard appleArtworkResolution?.request != request, pendingAppleArtwork?.request != request,
              let serverState = container?.serverState else { return }
        let allowNetwork = request.allowNetwork
        let sourceWidth = usesDesktopDetail ? LumaWideLayout.heroCoverArtSize : max(pageWidth, 400)
        let scale = serverState.usesCellularQuality ? min(displayScale, 1.5) : displayScale
        let provider = AppleMusicArtworkProvider.albums
        let order = AppleArtworkKind.albumHeroOrder(force: request.force)
        var result = await provider.albumPageArtwork(
            match: request.match, localIdentity: request.localIdentity,
            order: order, displayWidth: sourceWidth, scale: scale, allowNetwork: allowNetwork
        )
        guard !Task.isCancelled, activeAppleArtworkRequest == request else { return }
        if result.image == nil, result.palette == nil, allowNetwork {
            // An older local match can still supply the cover after a failed refresh.
            result = await provider.albumPageArtwork(
                match: request.match, localIdentity: request.localIdentity,
                order: order, displayWidth: sourceWidth, scale: scale, allowNetwork: false
            )
            guard !Task.isCancelled, activeAppleArtworkRequest == request else { return }
        }
        var resolution = AppleAlbumArtworkResolution(request: request, image: result.image, palette: result.palette,
                                                    catalog: result.catalog)
        if let key = albumThemeKey(for: resolution) {
            let theme = await AlbumThemeCache.shared.theme(for: key)
            guard !Task.isCancelled, activeAppleArtworkRequest == request else { return }
            resolution.preparedTheme = .init(key: key, theme: theme)
        }
        stageAppleArtwork(resolution)
    }

    func stageAppleArtwork(_ resolution: AppleAlbumArtworkResolution) {
        if appleArtworkAppearance == .visible {
            publishAppleArtwork(resolution)
        } else {
            pendingAppleArtwork = resolution
        }
    }

    func publishAppleArtwork(_ resolution: AppleAlbumArtworkResolution) {
        preparedAppleTheme = resolution.preparedTheme
        appleArtworkResolution = resolution
        let kind = resolution.image?.resource.kind.rawValue ?? "fallback"
        let cache = resolution.image.map { String(describing: $0.cacheState) } ?? "none"
        Logger.ui.debug("[ALBUM-ARTWORK] source=\(kind, privacy: .public) cache=\(cache, privacy: .public)")
    }

}
