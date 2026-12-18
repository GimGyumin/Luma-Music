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
    var usesWhiteAlbumInk: Bool {
        atmosphere.isThemed && !atmosphere.isLight
    }

    var albumChromeColorScheme: ColorScheme? {
        guard atmosphere.isThemed else { return nil }
        return usesWhiteAlbumInk ? .dark : .light
    }

    var albumStatusBarColorScheme: ColorScheme? {
        if !usesDesktopDetail, navChromeProgress == 0,
           let artwork = appleImmersiveArtwork,
           let color = artwork.topBackground ?? artwork.resource.frame.background {
            return LumaColors.prefersLightControl(on: Color(appleColor: color)) ? .dark : .light
        }
        if usesFullBleedArtwork, navChromeProgress == 0,
           let artworkAnalysis, artworkAnalysis.packedTopBackground != nil {
            return LumaColors.prefersLightControl(on: artworkAnalysis.topBackground) ? .dark : .light
        }
        return albumChromeColorScheme
    }

    var albumNavigationBarColorScheme: ColorScheme? {
        if !usesDesktopDetail, navChromeProgress == 0,
           appleImmersiveArtwork?.resource.frame.background != nil {
            return albumChromeColorScheme
        }
        return albumStatusBarColorScheme
    }

    var navigationInk: Color {
        switch albumNavigationBarColorScheme {
        case .light: .black
        case .dark: .white
        default: .primary
        }
    }

    var immersiveHeaderColors: (metadata: AlbumThemeRGB, circle: AlbumThemeRGB, circleInk: AlbumThemeRGB)? {
        guard usesFullBleedArtwork, let primary = albumBodyColors?.ink.primary else { return nil }
        let page = atmosphere.pageColor.resolve(in: EnvironmentValues())
        let background = AlbumThemeRGB(red: Double(page.red) * 255, green: Double(page.green) * 255,
                                       blue: Double(page.blue) * 255)
        return AlbumThemeEngine.immersiveHeaderColors(
            background: background, primary: primary, increaseContrast: colorSchemeContrast == .increased
        )
    }

    var heroTitleInk: Color {
        let lightBackground = atmosphere.isThemed ? atmosphere.isLight : colorScheme == .light
        return Color(albumRGB: lightBackground ? .black : AlbumThemeRGB(packed: 0xFFFBFC))
    }

    var nowPlayingRowAccent: Color {
        atmosphere.isThemed ? headerTextColor : LumaColors.accentForeground(on: plainPageBackground)
    }

    var heroButtonVariant: (background: Color, foreground: Color) {
        if let colors = albumBodyColors {
            return (Color(albumRGB: colors.controlBackgroundColor), Color(albumRGB: colors.controlForegroundColor))
        }
        return LumaColors.heroButtonVariant(on: atmosphere.isThemed ? atmosphere.pageColor : plainPageBackground,
                                    labelTint: artworkStyle == .faded ? atmosphere.pageColor : nil)
    }

    var atmosphere: AlbumAtmosphere {
        if let theme = nativeAlbumTheme { return .from(theme: theme) }
        let coverDerived = AlbumAtmosphere.from(
            dominantColor: contentBackgroundColor,
            colorScheme: colorScheme,
            increaseContrast: colorSchemeContrast == .increased,
            respectSystemAppearance: albumFollowsAppearance || colorScheme == .dark
        )
        guard let frame = appleImmersiveArtwork?.resource.frame,
              frame.orderedTextColors.contains(where: { $0 != nil }) else { return coverDerived }
        return AlbumAtmosphere.from(
            appleBackground: coverDerived.isThemed ? coverDerived.pageColor : plainPageBackground,
            appleTextColors: frame.orderedTextColors.map { $0.map(Color.init(appleColor:)) },
            increaseContrast: colorSchemeContrast == .increased
        )
    }

    var nativeAlbumTheme: AlbumTheme? {
        guard let key = activeAppleThemeKey else { return nil }
        if let preparedAppleTheme, preparedAppleTheme.key == key { return preparedAppleTheme.theme }
        // A system appearance change can render before the cached theme task completes.
        return AlbumThemeEngine.make(from: key.background, appearance: key.appearance)
    }

    var albumBodyColors: AlbumTheme.Content? {
        if let theme = nativeAlbumTheme { return theme.content }
        guard let request = fallbackInkRequest else { return nil }
        if let preparedFallbackInk, preparedFallbackInk.request == request { return preparedFallbackInk.content }
        // The first frame can precede SwiftUI's onChange delivery.
        return request.makeContent()
    }

    var relatedShelfIsLight: Bool {
        atmosphere.isThemed ? atmosphere.isLight : colorScheme == .light
    }

    var plainPageBackground: Color {
        Color(uiColor: .systemBackground)
    }

    var pageCoverColor: Color {
        atmosphere.isThemed ? atmosphere.pageColor : plainPageBackground
    }
}
