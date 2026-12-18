// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import UIKit

/// Album / cover detail atmosphere: raw artwork identity → appearance-specific palette
/// (Apple Music direction).
///
/// Internally the analysis is separated from the appearance: a `RawArtworkColorAnalysis`
/// is transformed independently into Light / Dark / player palettes via
/// `ArtworkColorTransformer`, so switching between Light and Dark never re-runs artwork
/// analysis — only the palette is rebuilt.
struct AlbumAtmosphere: Equatable, Sendable {
    /// Raw artwork identity seed (`.clear` = unresolved).
    let sourceColor: Color
    /// The page base tone (what the flat album page fills with).
    let pageColor: Color
    /// Elevated surface tone for toolbar / shelves / floating controls.
    let elevated: Color
    let gradientTop: Color
    let gradientMid: Color
    let gradientBottom: Color
    /// Semantic text hierarchy (primary → quaternary).
    let text1: Color
    let text2: Color
    let text3: Color
    let text4: Color
    var layoutLight: Bool? = nil

    var isThemed: Bool { sourceColor != .clear }
    var isLight: Bool { layoutLight ?? (isThemed && !LumaColors.prefersLightControl(on: pageColor)) }

    var preferredColorScheme: ColorScheme? {
        guard isThemed else { return nil }
        return isLight ? .light : .dark
    }

    /// All visible text & glyph ink is PURE white / black, decided only by the page
    /// luminance — no gray tiers, no cover tint. (Apple Music 26.4 simplification.)
    var contentColor: Color { isThemed ? (isLight ? .black : .white) : .primary }
    var secondaryContentColor: Color { contentColor }

    var controlGlassTint: Color {
        guard isThemed else { return Color.primary.opacity(0.18) }
        return isLight ? Color.black.opacity(0.12) : Color.white.opacity(0.28)
    }

    var coverShadowColor: Color {
        guard isThemed else { return .black.opacity(0.35) }
        return isLight ? Color.black.opacity(0.30) : Color.black.opacity(0.45)
    }

    var heroTheme: PlaylistTheme {
        PlaylistTheme(dominantColor: isThemed ? pageColor : .clear)
    }

    // MARK: - Factory (analysis-based, appearance-independent upstream)

    static func from(
        analysis: RawArtworkColorAnalysis,
        appearance: AlbumAppearance,
        respectSystemAppearance: Bool = false
    ) -> AlbumAtmosphere {
        let palette = ArtworkColorTransformer.page(from: analysis, increasedContrast: appearance.increaseContrast,
            systemLight: respectSystemAppearance ? appearance.isLight : nil)

        return AlbumAtmosphere(
            sourceColor: analysis.backgroundCandidate,
            pageColor: palette.base,
            elevated: palette.elevated,
            gradientTop: palette.top,
            gradientMid: palette.mid,
            gradientBottom: palette.bottom,
            text1: palette.text1,
            text2: palette.text2,
            text3: palette.text3,
            text4: palette.text4
        )
    }

    static func from(
        dominantColor: Color,
        colorScheme: ColorScheme,
        increaseContrast: Bool,
        respectSystemAppearance: Bool = false
    ) -> AlbumAtmosphere {
        guard dominantColor != .clear else { return .unthemed }
        return from(
            analysis: RawArtworkColorAnalysis(color: dominantColor),
            appearance: .from(colorScheme: colorScheme, increaseContrast: increaseContrast),
            respectSystemAppearance: respectSystemAppearance
        )
    }

    static func from(appleBackground: Color, appleTextColors: [Color?], increaseContrast: Bool, staticTall: Bool = false) -> AlbumAtmosphere {
        let minimum = increaseContrast ? 7.0 : 4.5
        // Some static posters prescribe solid white for both title and artist
        // on a pale sleeve. Darken the continuation below that image.
        let whiteHeadings = appleTextColors.prefix(2).compactMap { $0 }
        let needsDarkCanvas = staticTall && whiteHeadings.count == 2
            && whiteHeadings.allSatisfy { (LumaColors.sRGBLuminance(of: $0) ?? 0) >= 0.99 }
            && !LumaColors.meetsContrast(.white, on: appleBackground, minimum: 4.5)
        let background = needsDarkCanvas ? appleBackground.blended(with: .black, amount: 0.76) : appleBackground
        let palette = ArtworkColorTransformer.page(from: RawArtworkColorAnalysis(color: background))
        let highContrast: Color = LumaColors.prefersLightControl(on: background) ? .white : .black
        func ink(_ index: Int, blend: Double) -> Color {
            if appleTextColors.indices.contains(index), let published = appleTextColors[index],
               LumaColors.meetsContrast(published, on: background, minimum: minimum) {
                return published
            }
            if blend == 0 { return highContrast }
            let muted = highContrast.blended(with: background, amount: blend)
            return LumaColors.meetsContrast(muted, on: background, minimum: minimum) ? muted : highContrast
        }
        return AlbumAtmosphere(
            sourceColor: appleBackground, pageColor: background, elevated: palette.elevated,
            gradientTop: palette.top, gradientMid: background, gradientBottom: palette.bottom,
            text1: ink(0, blend: 0), text2: ink(1, blend: 0.07),
            text3: ink(2, blend: 0.12), text4: ink(3, blend: 0.16)
        )
    }

    static func from(theme: AlbumTheme) -> AlbumAtmosphere {
        let base = Color(albumRGB: theme.adjustedBackgroundColor)
        return .init(sourceColor: Color(albumRGB: theme.originalBackgroundColor), pageColor: base,
                     elevated: Color(albumRGB: theme.shelfBackgroundColor), gradientTop: base, gradientMid: base,
                     gradientBottom: base, text1: Color(albumRGB: theme.ink.primary),
                     text2: Color(albumRGB: theme.ink.secondary), text3: Color(albumRGB: theme.ink.tertiary),
                     text4: Color(albumRGB: theme.ink.tertiary), layoutLight: theme.isLightLayout)
    }

    /// Legacy bridge for callers using `DynamicAlbumPalette.Appearance`. All appearances
    /// map to the same appearance-independent page palette.
    static func from(
        dominantColor: Color,
        appearance: DynamicAlbumPalette.Appearance = .dark
    ) -> AlbumAtmosphere {
        guard dominantColor != .clear else { return .unthemed }
        let analysis = RawArtworkColorAnalysis(color: dominantColor)
        let increaseContrast: Bool
        switch appearance {
        case .light, .dark:
            increaseContrast = false
        case .increasedContrast:
            increaseContrast = true
        }
        return from(
            analysis: analysis,
            appearance: AlbumAppearance(isLight: false, increaseContrast: increaseContrast)
        )
    }

    static func from(
        palette: ArtworkPalette,
        appearance: DynamicAlbumPalette.Appearance = .dark
    ) -> AlbumAtmosphere {
        from(dominantColor: palette.background, appearance: appearance)
    }

    /// Resolve the legacy flattened `DynamicAlbumPalette.Appearance` from the system
    /// color scheme + Increase Contrast accessibility flag.
    static func appearance(
        colorScheme: ColorScheme,
        increaseContrast: Bool
    ) -> DynamicAlbumPalette.Appearance {
        if increaseContrast { return .increasedContrast }
        return colorScheme == .light ? .light : .dark
    }

    private static let unthemed = AlbumAtmosphere(
        sourceColor: .clear,
        pageColor: .clear,
        elevated: .clear,
        gradientTop: .clear,
        gradientMid: .clear,
        gradientBottom: .clear,
        text1: .primary,
        text2: .secondary,
        text3: .secondary,
        text4: .secondary
    )
}

/// The appearance context used to build a palette. Unlike the legacy flattened
/// `DynamicAlbumPalette.Appearance`, it preserves BOTH the light/dark axis and the
/// increased-contrast flag, so high-contrast light and high-contrast dark remain distinct.
struct AlbumAppearance: Equatable, Sendable {
    let isLight: Bool
    let increaseContrast: Bool

    static func from(colorScheme: ColorScheme, increaseContrast: Bool) -> AlbumAppearance {
        AlbumAppearance(isLight: colorScheme == .light, increaseContrast: increaseContrast)
    }
}
