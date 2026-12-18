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
    var appleImmersiveArtwork: LoadedAppleArtwork? {
        guard let request = appleArtworkRequest, appleArtworkResolution?.request == request else { return nil }
        return appleArtworkResolution?.image
    }

    var albumMotionSelection: MotionArtworkSelection? {
        guard albumContentVisible, appleArtworkAppearance == .visible,
              let resolution = appleArtworkResolution, resolution.request == appleArtworkRequest,
              let catalog = resolution.catalog else { return nil }
        return .album(catalog, immersive: usesFullBleedArtwork)
    }

    var albumMotionAllowsNetwork: Bool {
        guard let state = container?.serverState else { return false }
        return state.isOnline && !state.isNetworkConstrained
    }

    var usesAppleImmersiveArtwork: Bool { appleImmersiveArtwork != nil }

    var appleTallHeightRatio: CGFloat? {
        guard let artwork = appleImmersiveArtwork, artwork.resource.kind.isAlbumTall else { return nil }
        return artwork.heightRatio
    }

    var artworkStyle: AlbumArtworkStyle {
        if usesAppleImmersiveArtwork { return .faded }
        guard forceImmersiveAlbums else { return .standard }
        let preferred = artworkPreference.style(analysis: artworkAnalysis)
        return preferred == .standard ? .faded : preferred
    }

    var usesFullBleedArtwork: Bool { artworkStyle != .standard }

    var albumControlSide: CGFloat {
        usesDesktopDetail || artworkStyle == .uniform ? LumaAlbumLayout.controlSide : LumaAlbumLayout.compactControlSide
    }

    var contentBackgroundColor: Color {
        if let color = appleImmersiveArtwork?.resource.frame.background { return Color(appleColor: color) }
        switch artworkStyle {
        case .uniform: return artworkAnalysis?.background ?? dominantColor
        case .faded: return artworkAnalysis?.fadedBackground
            ?? (dominantColor == .clear ? AlbumArtworkStyle.fadedContentBackground : dominantColor)
        case .standard: return dominantColor
        }
    }

    var heroHeight: CGFloat {
        if let ratio = appleTallHeightRatio {
            return pageWidth * (ratio + LumaAlbumLayout.fadedTallArtworkHeadroom)
        }
        return usesFullBleedArtwork ? pageWidth : max(LumaAlbumLayout.minimumCoverSide, pageWidth - LumaAlbumLayout.coverSideInset * 2)
    }

    func albumArtworkShadow(fallback: Color) -> Color {
        guard let effects = nativeAlbumTheme?.artworkVisualEffects else { return fallback }
        return .black.opacity(reduceAlbumTransparency ? min(effects.shadowOpacity, 0.25) : effects.shadowOpacity)
    }

    var effectiveInitialImage: PlatformImage? {
        artworkImageCache.cachedImage(for: albumCoverId, tier: .hero)
            ?? (albumCoverId == (coverArtId ?? albumId) ? seedCoverImage : nil)
            ?? artworkImageCache.cachedImage(for: albumCoverId)
    }

    var albumArtworkReveal: CoverArtReveal {
        CoverArtReveal(
            placeholder: usesFullBleedArtwork ? .clear : headerTextColor.opacity(0.075),
            artworkAnimation: AlbumDetailRevealStage.artwork.animation
        )
    }

    func revealPreparedArtwork() {
        appleArtworkAppearance = .visible
        if let pendingAppleArtwork {
            self.pendingAppleArtwork = nil
            if pendingAppleArtwork.request == appleArtworkRequest {
                publishAppleArtwork(pendingAppleArtwork)
            }
        }
    }
}
