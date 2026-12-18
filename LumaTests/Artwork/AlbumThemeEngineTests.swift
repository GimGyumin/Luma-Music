// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import Luma

@Suite("Album theme colors")
struct AlbumThemeEngineTests {
    @Test(arguments: [0x000000, 0xffffff, 0x808080, 0xff0000, 0x0000ff, 0x5a80c5, 0xa87b52, 0x010a0b])
    func oklchRoundTrip(_ packed: Int) {
        let color = AlbumThemeRGB(packed: packed)
        #expect(color.oklch.rgb == color)
        #expect((0..<360).contains(color.oklch.hue))
    }

    @Test func validatesHexAndNormalizesNonFiniteValues() {
        #expect(AlbumThemeRGB(hex: " #5A80c5 ")?.packed == 0x5a80c5)
        #expect(AlbumThemeRGB(hex: "##5a80c5") == nil)
        #expect(AlbumThemeRGB(hex: "+12345") == nil)
        #expect(AlbumThemeRGB(hex: "11223z") == nil)
        #expect(AlbumThemeRGB(hex: "123") == nil)
        #expect(AlbumThemeRGB(red: .nan, green: .infinity, blue: 285).packed == 0x0000ff)
        #expect(AlbumOKLCH(lightness: 0.3, chroma: 0.2, hue: -20).hue == 340)
        #expect(AlbumOKLCH(lightness: .nan, chroma: .infinity, hue: .nan).rgb == .black)
        #expect(AlbumThemeRGB(packed: 0x808080).oklch.hue == 0)
    }

    @Test func separatesThemeLuminanceAndWCAGContrast() {
        #expect(AlbumThemeRGB(packed: 0xff0000).themeLuminance == 0.222)
        #expect(AlbumThemeRGB(packed: 0x00ff00).themeLuminance == 0.717)
        #expect(AlbumThemeRGB(packed: 0x0000ff).themeLuminance == 0.061)
        #expect(AlbumThemeRGB(packed: 0xff0000).relativeLuminance == 0.2126)
        #expect(AlbumThemeRGB.white.contrast(on: .black) == 21)
    }

    @Test func reproducesPublishedSpringColors() {
        let source = AlbumThemeRGB(packed: 0x5a80c5)
        let dark = AlbumThemeEngine.make(from: source, appearance: .init(isLight: false))
        #expect(dark.adjustedBackgroundColor.packed == 0x082966)
        #expect(dark.uncorrectedInk.secondary.packed == 0x84a5e2)
        #expect(dark.uncorrectedInk.tertiary.packed == 0x496aa7)
        #expect(dark.shelfBackgroundColor.packed == 0x001f5c)
        let light = AlbumThemeEngine.make(from: source, appearance: .init(isLight: true))
        #expect(light.isDarkLayout)
        #expect(light.adjustedBackgroundColor.packed == 0x4d73b8)
        #expect(light.uncorrectedInk.secondary.packed == 0xc9efff)
        #expect(light.uncorrectedInk.tertiary.packed == 0x8eb4f9)
        #expect(light.shelfBackgroundColor.packed == 0x4369ae)
        #expect(light.ink.tertiary.contrast(on: light.adjustedBackgroundColor) >= 4.5)
        #expect(light.shelfInk.tertiary.contrast(on: light.shelfBackgroundColor) >= 4.5)
    }

    @Test(arguments: [0xbdbfb4, 0xfb9b7f])
    func standardCatalogCanvasUsesOriginalInLightAndAdaptsToDark(_ packed: Int) {
        let source = AlbumThemeRGB(packed: packed)
        let light = AlbumThemeEngine.make(from: source, appearance: .init(isLight: true, usesCatalogBackground: true))
        let dark = AlbumThemeEngine.make(from: source, appearance: .init(isLight: false, usesCatalogBackground: true))

        #expect(light.adjustedBackgroundColor == source)
        #expect(dark.originalBackgroundColor == source)
        #expect(dark.isDarkLayout)
        #expect(dark.adjustedBackgroundColor != light.adjustedBackgroundColor)
        #expect(dark.adjustedOKLCHLightness <= 0.304)
        #expect(dark.ink.primary.contrast(on: dark.adjustedBackgroundColor) >= 4.5)
    }

    @Test func floweringUsesBrowserProfileWithoutChangingThePage() {
        let source = AlbumThemeRGB(packed: 0xa87b52)
        let browser = AlbumThemeEngine.make(from: source, appearance: .init(isLight: false), systemColors: .browser)
        let apple = AlbumThemeEngine.make(from: source, appearance: .init(isLight: false))
        #expect(browser.adjustedBackgroundColor.packed == 0x492200)
        #expect(browser.uncorrectedInk.secondary.packed == 0xeac3a6)
        #expect(browser.uncorrectedInk.tertiary.packed == 0xb79073)
        #expect(browser.shelfBackgroundColor.packed == 0x3f1800)
        #expect(apple.adjustedBackgroundColor == browser.adjustedBackgroundColor)
        #expect(apple.uncorrectedInk != browser.uncorrectedInk)
    }

    @Test func appliesThemeAndAccessibilityIndependently() {
        let normal = AlbumThemeEngine.make(from: .white, appearance: .init(isLight: true))
        let increased = AlbumThemeEngine.make(from: .white, appearance: .init(isLight: true, increaseContrast: true))
        let dark = AlbumThemeEngine.make(from: .white, appearance: .init(isLight: false))
        #expect(normal.isLightLayout && dark.isDarkLayout)
        #expect(normal.controlBackgroundColor == .black && dark.controlBackgroundColor == .white)
        #expect(normal.uncorrectedInk.secondary.packed == 0x808080)
        #expect(normal.uncorrectedInk.tertiary.packed == 0xc6c6c6)
        #expect(increased.adjustedBackgroundColor == normal.adjustedBackgroundColor)
        #expect(increased.ink.tertiary.contrast(on: increased.adjustedBackgroundColor) >= 7)
        #expect(dark.adjustedOKLCHLightness <= 0.304)
        let nearBoundary = [175, 176].map { AlbumThemeRGB(packed: $0 * 0x010101) }
        #expect(!AlbumThemeEngine.make(from: nearBoundary[0], appearance: .init(isLight: true)).isLightLayout)
        #expect(AlbumThemeEngine.make(from: nearBoundary[1], appearance: .init(isLight: true)).isLightLayout)
        #expect(AlbumThemeRGB(packed: 0x808080).blended(with: .black, alpha: 0.5, multiply: true).packed == 0x202020)
    }

    @Test func tenCentimetersUsesWhiteInkEvenWhenBlackWouldHaveHigherContrast() {
        // Public standard artwork from album 1829625753.
        let source = AlbumThemeRGB(packed: 0x8babc9)
        let light = AlbumThemeEngine.make(from: source, appearance: .init(isLight: true))
        let dark = AlbumThemeEngine.make(from: source, appearance: .init(isLight: false))
        #expect(light.originalLuminance == 0.385)
        #expect(light.isDarkLayout && dark.isDarkLayout)
        #expect(AlbumThemeRGB.black.contrast(on: light.adjustedBackgroundColor)
            > AlbumThemeRGB.white.contrast(on: light.adjustedBackgroundColor))
        #expect(light.ink.primary == .white && dark.ink.primary == .white)
        #expect(light.ink.secondary.relativeLuminance > light.adjustedBackgroundColor.relativeLuminance)
        #expect(light.ink.tertiary.relativeLuminance > light.adjustedBackgroundColor.relativeLuminance)
        #expect(light.controlBackgroundColor == .white && light.content.circleForeground == .white)
        #expect(light.content.circleForeground.contrast(on: light.content.circleBackground) >= 3)
        let increased = AlbumThemeEngine.make(from: source, appearance: .init(isLight: true, increaseContrast: true))
        #expect(increased.adjustedBackgroundColor == light.adjustedBackgroundColor)
        #expect(increased.isDarkLayout)
        #expect(increased.ink.primary.contrast(on: increased.adjustedBackgroundColor)
            > light.ink.primary.contrast(on: light.adjustedBackgroundColor))
    }

    @Test func localCoverPolarityComesFromTheOriginalEvenWhenTheCanvasWouldSuggestTheOpposite() {
        let brightSurface = AlbumThemeRGB(packed: 0x98a4b5)
        let darkSurface = AlbumThemeRGB(packed: 0x303846)
        let darkOnBright = AlbumThemeEngine.contentColors(original: .init(packed: 0x5a80c5),
            background: brightSurface, shelf: brightSurface, appearance: .init(isLight: true))
        let lightOnDark = AlbumThemeEngine.contentColors(original: .white,
            background: darkSurface, shelf: darkSurface, appearance: .init(isLight: true))
        #expect(darkOnBright.ink.primary == .white)
        #expect(lightOnDark.ink.primary == .black)
        #expect(darkOnBright.controlBackgroundColor == .white && lightOnDark.controlBackgroundColor == .black)
        let darkInDarkMode = AlbumThemeEngine.contentColors(original: .white,
            background: darkSurface, shelf: darkSurface, appearance: .init(isLight: false))
        #expect(darkInDarkMode.ink.primary == .white)
        #expect(darkInDarkMode.circleBackground == darkSurface.blended(with: .init(packed: 0x232323), multiply: false))
    }

    @Test func immersiveHeaderUsesTheResolvedCanvasForAccentAndMetadata() {
        let dark = AlbumThemeRGB(packed: 0x2b2f2e)
        let darkRoles = AlbumThemeEngine.immersiveHeaderColors(background: dark, primary: .white, increaseContrast: false)
        #expect(darkRoles.metadata == .init(packed: 0xbfc1c0))
        #expect(darkRoles.circle == .init(packed: 0x3e4241))
        #expect(darkRoles.circleInk == .white)

        let light = AlbumThemeRGB(packed: 0xf5ecde)
        let lightRoles = AlbumThemeEngine.immersiveHeaderColors(background: light, primary: .black, increaseContrast: false)
        #expect(lightRoles.metadata.contrast(on: light) >= 4.5)
        #expect(lightRoles.circleInk == .black)
        #expect(lightRoles.circle.themeLuminance < light.themeLuminance)
    }

    @Test func maskAndEffectsPreserveTheirIndependentInputs() {
        let stops = AlbumThemeEngine.tallMask
        #expect(stops.count == 17)
        #expect(stops.first?.location == 0 && stops.first?.opacity == 0)
        #expect(stops[8].location == 0.24 && stops[8].opacity == 128.0 / 255)
        #expect(stops.last?.location == 0.48 && stops.last?.opacity == 1)
        let dark = ArtworkVisualEffects(luminance: 0.25, lightness: 0.5, isLight: false)
        let light = ArtworkVisualEffects(luminance: 0.25, lightness: 0.5, isLight: true)
        #expect(abs(dark.contrastGradientOpacity - 0.09) < 1e-9)
        #expect(abs(light.contrastGradientOpacity - 0.02) < 1e-9)
        #expect(abs(light.baseBorderOpacity - (dark.baseBorderOpacity - 0.025)) < 1e-9)
        #expect(abs(dark.shadowOpacity - (0.73 - 0.58 * pow(0.5, 0.28))) < 1e-9)
        #expect(abs(dark.refractionBorderOpacity - 0.435) < 1e-9)
        #expect(abs(dark.sheenOverlayOpacity - 0.095) < 1e-9)
    }

    @Test func separatorsKeepThePagesHueAndChroma() {
        // "Off the Wall"-shaped page: a deep brown. Apple Music's rules are the page's own
        // brown lifted in lightness (#73583D on #3D2813, 2.1:1) — never a white composite,
        // which is what the doubled surface tint produced (a near-white gray rule).
        let page = AlbumThemeRGB(packed: 0x432d14)                 // (67, 45, 20)
        let dark = AlbumThemeEngine.contentColors(original: page, background: page, shelf: page,
                                                 appearance: .init(isLight: false))
        let divider = dark.ink.divider
        #expect(abs(divider.oklch.hue - page.oklch.hue) < 2)
        #expect(divider.oklch.chroma > page.oklch.chroma * 0.9)
        #expect(divider.oklch.lightness > page.oklch.lightness)
        let ratio = page.contrast(on: divider)
        #expect(ratio > 1.9 && ratio < 2.4)
        // A rule on a warm page stays warm; gray means it lost the page's hue.
        #expect(divider.red > divider.blue + 0x28)

        let lightPage = AlbumThemeRGB(packed: 0xf2efe9)
        let light = AlbumThemeEngine.contentColors(original: lightPage, background: lightPage, shelf: lightPage,
                                                  appearance: .init(isLight: true))
        #expect(light.ink.divider.oklch.lightness < lightPage.oklch.lightness)
        #expect(abs(light.ink.divider.oklch.hue - lightPage.oklch.hue) < 2)
        #expect(lightPage.contrast(on: light.ink.divider) > 1.2)

        // A pure-black page (Thriller-shaped) still carries a visible rule.
        let blackPage = AlbumThemeRGB(packed: 0x000000)
        let black = AlbumThemeEngine.contentColors(original: blackPage, background: blackPage, shelf: blackPage,
                                                  appearance: .init(isLight: false))
        #expect(blackPage.contrast(on: black.ink.divider) > 1.3)
        #expect(black.ink.divider.themeLuminance > 0.015)
    }

    @Test func darkPageInkKeepsThePagesTint() {
        let page = AlbumThemeRGB(packed: 0x432d14)                 // (67, 45, 20)
        let dark = AlbumThemeEngine.contentColors(original: page, background: page, shelf: page,
                                                 appearance: .init(isLight: false))
        // Track numbers / durations: the page plus 0x7C neutral, which is exactly what Apple
        // measures on its own brown page — (185,165,141) on (61,40,19).
        #expect(dark.ink.secondary == page.adding(0x7c))
        #expect(dark.ink.secondary.contrast(on: page) > 4.5)
        // Metadata bar and accessory glyphs are lifted to the body floor by adding neutral
        // light, so they stay a brown tint at ~4.5:1 instead of a neutral gray.
        #expect(dark.ink.tertiary.contrast(on: page) >= 4.5)
        #expect(abs(dark.ink.tertiary.oklch.hue - page.oklch.hue) < 4)
        #expect(dark.ink.tertiary.red > dark.ink.tertiary.blue + 0x20)
        // The lift must not invent contrast the rest of the theme does not have.
        #expect(dark.ink.primary == .white)
    }

    @Test func increasedContrastSeparatorsStillReachThreeToOne() {
        let page = AlbumThemeRGB(packed: 0x432d14)
        let increased = AlbumThemeEngine.contentColors(original: page, background: page, shelf: page,
                                                      appearance: .init(isLight: false, increaseContrast: true))
        #expect(increased.ink.divider.contrast(on: page) >= 3)
        #expect(abs(increased.ink.divider.oklch.hue - page.oklch.hue) < 6)
        #expect(increased.ink.secondary.contrast(on: page) >= 6.9)
    }

    @Test func cacheSeparatesArtworkVersionAppearanceAndAlbum() async {
        let cache = AlbumThemeCache()
        func key(_ album: String, _ kind: String = "square", version: Int = 0, light: Bool = false) -> AlbumThemeCache.Key {
            .init(albumIdentity: album, displayedArtwork: kind, paletteArtwork: kind,
                  displayedTemplate: "cover", paletteTemplate: "palette", artworkVersion: version,
                  background: .white, appearance: .init(isLight: light))
        }
        #expect(Set([key("album-a"), key("album-b"), key("album-a", "tall"),
                     key("album-a", version: 1), key("album-a", light: true)]).count == 5)
        let dark = await cache.theme(for: key("album-a"))
        #expect(await cache.theme(for: key("album-a")) == dark)
        #expect(await cache.theme(for: key("album-a", light: true)).isLightLayout)
    }
}
