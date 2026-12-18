// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import SwiftUI
import CoreGraphics
@testable import Luma

/// Verifies the appearance-independent raw analysis → independent Light/Dark palette
/// pipeline. The color-level seeds below stand in for the 15 artwork families from the
/// design brief; raster-only families (black+white mix, multi-color, gradient, photographic)
/// are represented by representative single-color seeds here and require image fixtures
/// for full-fidelity verification.
struct ArtworkColorAnalysisTests {
    @Test func whiteSleeveWithDarkPortraitAndSideLetteringDoesNotTurnSilver() throws {
        let context = try #require(CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 8,
            bytesPerRow: 512, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 128, height: 128))
        context.setFillColor(CGColor(gray: 0.04, alpha: 1))
        context.fill(CGRect(x: 108, y: 0, width: 20, height: 128))
        context.fill(CGRect(x: 30, y: 0, width: 60, height: 106))
        let palette = AlbumColorAnalyzer.generateArtworkPalette(from: try #require(context.makeImage()))
        let rgb = try #require(ArtworkColorMath.srgb(palette.background))
        #expect(min(rgb.0, rgb.1, rgb.2) >= 0.95)
        let page = AlbumAtmosphere.from(palette: palette)
        #expect(page.isLight)
        #expect(page.contentColor == .black)
    }

    @Test func photographicWarmFieldSurvivesABlackSubject() throws {
        // "Off the Wall"-shaped sleeve: a terracotta wall, a black suit filling the centre,
        // a white shirt, light lettering and a mint window. The largest *region* is the suit
        // and the light pixels disagree on a hue, so the page must follow the wall instead of
        // averaging those fields into the muddy gray that the old rules produced.
        let size = 128
        let context = try #require(CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
            bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        func fill(_ rect: CGRect, _ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) {
            context.setFillColor(CGColor(red: red, green: green, blue: blue, alpha: 1))
            context.fill(rect)
        }
        fill(CGRect(x: 0, y: 0, width: 128, height: 128), 173.0 / 255, 128.0 / 255, 109.0 / 255) // wall
        fill(CGRect(x: 0, y: 0, width: 26, height: 64), 185.0 / 255, 152.0 / 255, 132.0 / 255)   // lit wall
        fill(CGRect(x: 34, y: 0, width: 60, height: 104), 39.0 / 255, 39.0 / 255, 32.0 / 255)    // suit
        fill(CGRect(x: 46, y: 62, width: 36, height: 42), 246.0 / 255, 246.0 / 255, 240.0 / 255) // shirt
        fill(CGRect(x: 104, y: 0, width: 24, height: 96), 150.0 / 255, 183.0 / 255, 186.0 / 255) // window
        fill(CGRect(x: 6, y: 96, width: 30, height: 8), 250.0 / 255, 250.0 / 255, 248.0 / 255)   // lettering

        let palette = AlbumColorAnalyzer.generateArtworkPalette(from: try #require(context.makeImage()))
        let hsb = try #require(ArtworkColorMath.hsb(palette.background))
        #expect(hsb.s >= 0.25, "the wall must survive as a chromatic seed (saturation \(hsb.s))")
        let degrees = hsb.h * 360
        // The wall cluster alone sits at 18°; the artwork's chromatic pixels as a whole sit
        // at 26–31°, and that is where Apple Music's 30° page comes from. The seed must sit
        // on the artwork's own warm tone, not on the cooler edge of one cluster.
        #expect(degrees >= 18 && degrees <= 40, "hue \(degrees)° left the artwork's warm range")
        #expect(hsb.b >= 0.45 && hsb.b <= 0.85, "seed brightness \(hsb.b) is no longer a mid tone")
    }

    @Test func darkPageKeepsTheArtworksChroma() throws {
        // A luminance scale alone preserves chromaticity but halves OKLab chroma, which is
        // how a terracotta page became the gray-brown of the screenshot (HSL S 25 %).
        // Apple's page for the same sleeve is #3D2813 (HSL 30°, S 53 %, L 16 %).
        let seed = Color(.sRGB, red: 170.0 / 255, green: 127.0 / 255, blue: 108.0 / 255)
        let palette = ArtworkColorTransformer.page(from: RawArtworkColorAnalysis(color: seed),
                                                   systemLight: false)
        #expect(!palette.isLight)
        let rgb = try #require(ArtworkColorMath.srgb(palette.base))
        let luminance = ArtworkColorMath.relativeLuminance(rgb.0, rgb.1, rgb.2)
        #expect(luminance >= 0.028 && luminance <= 0.036,
                "dark page luminance \(luminance) left the Apple Music band")
        let page = try #require(ArtworkColorMath.hsb(palette.base))
        let seedHSB = try #require(ArtworkColorMath.hsb(seed))
        #expect(page.s >= 0.55, "dark page lost its chroma (S \(page.s))")
        #expect(abs(page.h - seedHSB.h) < 0.01, "dark page drifted off the artwork's hue")
        // White body ink stays far above the floor.
        #expect(ArtworkColorMath.contrastRatio(1, luminance) >= 12)
    }

    @Test func lightPageBackgroundStillLiftsInsteadOfDimming() throws {
        // The same transform lifts a pale seed on a light system — the dark-page chroma pass
        // must not touch it.
        let seed = Color(.sRGB, red: 235.0 / 255, green: 205.0 / 255, blue: 217.0 / 255)
        let palette = ArtworkColorTransformer.page(from: RawArtworkColorAnalysis(color: seed),
                                                   systemLight: true)
        #expect(palette.isLight)
        let rgb = try #require(ArtworkColorMath.srgb(palette.base))
        #expect(ArtworkColorMath.relativeLuminance(rgb.0, rgb.1, rgb.2) >= 0.42)
    }

    @Test func singleHuePastelSleeveKeepsItsField() throws {
        // A genuinely pastel sleeve is hue-coherent, so the field gate must still let it through.
        let size = 128
        let context = try #require(CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
            bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1.0, green: 0.80, blue: 0.85, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 128, height: 128))
        context.setFillColor(CGColor(red: 0.98, green: 0.77, blue: 0.82, alpha: 1))
        context.fill(CGRect(x: 36, y: 36, width: 56, height: 56))
        let palette = AlbumColorAnalyzer.generateArtworkPalette(from: try #require(context.makeImage()))
        let hsb = try #require(ArtworkColorMath.hsb(palette.background))
        #expect(hsb.b >= 0.60, "pastel sleeve should stay light, got brightness \(hsb.b)")
        #expect(hsb.s >= 0.03, "pastel sleeve should keep a tint, got saturation \(hsb.s)")
    }

    @Test func nearWhiteAppleBackgroundStaysLightWithUnreadablePublishedInk() {
        let page = AlbumAtmosphere.from(appleBackground: .white, appleTextColors: [.white], increaseContrast: false)
        #expect(page.pageColor == .white)
        #expect(page.text1 == .black)
    }

    @Test func staticPosterWithWhiteHeadingsOnPaleSleeveDarkensOnlyItsPage() {
        let sleeve = Color(.sRGB, red: 183.0 / 255, green: 189.0 / 255, blue: 187.0 / 255)
        let ink: [Color?] = [.white, .white, .brown, nil]
        let poster = AlbumAtmosphere.from(appleBackground: sleeve, appleTextColors: ink,
                                          increaseContrast: false, staticTall: true)
        #expect(poster.sourceColor == sleeve)
        #expect(!poster.isLight)
        #expect(poster.text1 == .white)
        #expect(poster.text2 == .white)
        #expect(contrast(poster.text3, on: poster.pageColor) >= 4.5)

        let motion = AlbumAtmosphere.from(appleBackground: sleeve, appleTextColors: ink, increaseContrast: false)
        #expect(motion.pageColor == sleeve)
    }

    @Test(arguments: [false, true])
    func thriller40PreservesPublishedBackgroundAndCorrectsDarkInk(increaseContrast: Bool) {
        let silver = Color(.sRGB, red: 96.0 / 255, green: 96.0 / 255, blue: 96.0 / 255)
        let published = [(4.0, 8.0, 12.0), (20, 21, 23), (28, 32, 35), (41, 42, 44)].map {
            Color(.sRGB, red: $0.0 / 255, green: $0.1 / 255, blue: $0.2 / 255)
        }
        let page = AlbumAtmosphere.from(appleBackground: silver, appleTextColors: published,
                                        increaseContrast: increaseContrast)
        #expect(page.sourceColor == silver)
        #expect(page.pageColor == silver)
        #expect(!page.isLight)
        #expect(page.text1 == .white)
        for text in [page.text1, page.text2, page.text3, page.text4] {
            #expect(contrast(text, on: page.pageColor) >= 4.5)
        }
    }

    @Test func availableAndReadableAppleTextKeepsItsOwnRole() {
        let third = Color(.sRGB, red: 0.22, green: 0.26, blue: 0.25)
        let page = AlbumAtmosphere.from(appleBackground: .white, appleTextColors: [.black, nil, third],
                                        increaseContrast: false)
        #expect(page.text1 == .black)
        #expect(page.text2 != third)
        #expect(page.text3 == third)
    }

    @Test(arguments: [0.60, 0.70, 0.82])
    func mediumGrayAlbumUsesLegibleInk(brightness: Double) throws {
        let page = AlbumAtmosphere.from(dominantColor: Color(.sRGB, red: brightness, green: brightness, blue: brightness))
        #expect(page.isLight)
        #expect(page.contentColor == .black)
        #expect(contrast(page.contentColor, on: page.pageColor) >= 4.5)
    }


    @Test(arguments: seeds)
    func albumAppearancePoliciesPreserveIdentityAndContrast(seed: (name: String, color: Color)) {
        let analysis = RawArtworkColorAnalysis(color: seed.color)
        #expect(ArtworkColorTransformer.page(from: analysis).base == seed.color)
        for highContrast in [false, true] {
            for light in [nil, true, false] as [Bool?] {
                let palette = ArtworkColorTransformer.page(from: analysis, increasedContrast: highContrast, systemLight: light)
                if let light { #expect(palette.isLight == light) }
                let ink: Color = palette.isLight ? .black : .white
                let minimum = highContrast ? 7.0 : 4.5
                #expect(contrast(ink, on: palette.base) >= minimum)
                #expect(contrast(palette.text2, on: palette.base) >= minimum)
            }
        }
    }

    nonisolated private static let seeds: [(name: String, color: Color)] = [
        ("pure-black", Color(red: 0.00, green: 0.00, blue: 0.00)),
        ("pure-white", Color(red: 1.00, green: 1.00, blue: 1.00)),
        ("black-white-mix", Color(red: 0.50, green: 0.50, blue: 0.50)),
        ("red", Color(red: 0.85, green: 0.13, blue: 0.20)),
        ("blue", Color(red: 0.00, green: 0.20, blue: 0.90)),
        ("green", Color(red: 0.09, green: 0.70, blue: 0.33)),
        ("pastel", Color(red: 1.00, green: 0.80, blue: 0.85)),
        ("silver", Color(red: 0.78, green: 0.80, blue: 0.82)),
        ("gold", Color(red: 0.85, green: 0.65, blue: 0.13)),
        ("portrait-skin", Color(red: 0.92, green: 0.68, blue: 0.55)),
        ("colorful-multicolor", Color(red: 0.95, green: 0.45, blue: 0.00)),
        ("mostly-white", Color(red: 0.97, green: 0.97, blue: 0.98)),
        ("mostly-black", Color(red: 0.02, green: 0.02, blue: 0.03)),
        ("gradient", Color(red: 0.60, green: 0.30, blue: 0.90)),
        ("photographic", Color(red: 0.00, green: 0.50, blue: 0.50)),
    ]

    @Test(arguments: seeds)
    func lightAndDarkPalettesAreIndependentAndReadable(seed: (name: String, color: Color)) {
        let analysis = RawArtworkColorAnalysis(color: seed.color)
        let light = ArtworkColorTransformer.lightPage(from: analysis)
        let dark = ArtworkColorTransformer.darkPage(from: analysis)

        // Dark palette must always be dark. Light palette is dark-adaptive for black /
        // deep-chromatic artwork (Identity First) — otherwise it must be light.
        #expect(!dark.isLight, "\(seed.name): dark palette should be dark")
        let expectsDarkAdaptive = Self.isDarkAdaptiveSeed(seed.color)
        #expect(light.isLight == !expectsDarkAdaptive, "\(seed.name): light palette dark-adaptive mismatch (expectsDarkAdaptive: \(expectsDarkAdaptive))")

        // Primary text must meet WCAG AA (4.5:1) on both appearances.
        let lightContrast = contrast(light.text1, on: light.base)
        let darkContrast = contrast(dark.text1, on: dark.base)
        #expect(lightContrast >= 4.5, "\(seed.name): light text1 contrast \(lightContrast)")
        #expect(darkContrast >= 4.5, "\(seed.name): dark text1 contrast \(darkContrast)")

        // Elevated surface must be distinct from base in both appearances.
        #expect(light.elevated != light.base, "\(seed.name): light elevated == base")
        #expect(dark.elevated != dark.base, "\(seed.name): dark elevated == base")
    }

    @Test
    func lightDarkAdaptiveForDeepChromatic() {
        // Immortal-like: deep blue/purple should stay a dark chromatic atmosphere in Light
        // Mode with WHITE text (semantic flip), never a light lavender-gray.
        let color = ArtworkColorMath.color(h: 250.0 / 360.0, s: 0.60, b: 0.35)
        let light = ArtworkColorTransformer.lightPage(from: RawArtworkColorAnalysis(color: color))

        #expect(!light.isLight, "Deep chromatic should produce a dark background in Light")
        let deg = hue(light.base) * 360.0
        #expect(deg >= 200.0 && deg <= 290.0, "hue drifted \(deg)")
        #expect(brightness(light.base) <= 0.45, "base too bright")
        #expect(contrast(light.text1, on: light.base) >= 7.0, "white text contrast too low")
    }

    @Test
    func lightDarkAdaptiveForBlackArtwork() {
        // Thriller-like: pure black artwork stays near-black in Light Mode with white text.
        let light = ArtworkColorTransformer.lightPage(from: RawArtworkColorAnalysis(color: .black))

        #expect(!light.isLight)
        #expect(brightness(light.base) <= 0.15, "black artwork base should stay near-black")
        #expect(contrast(light.text1, on: light.base) >= 10.0, "white text contrast too low")
    }

    @Test
    func lightBorderOverridesDarkSubject() {
        // "Bad": dark center subject but a light/white border → must stay a light theme with
        // dark text, not flip to dark. Build a black-backed analysis, then flip borderIsLight
        // to reproduce the white-edged artwork the analyzer now reports.
        var lightBorder = RawArtworkColorAnalysis(color: .black)
        lightBorder.borderIsLight = true
        let light = ArtworkColorTransformer.lightPage(from: lightBorder)
        #expect(light.isLight, "light border must force a light page")
        #expect(contrast(light.text1, on: light.base) >= 4.5, "dark text contrast too low")
    }

    @Test
    func lightMidToneNeutralIsDarkAdaptive() {
        // "Thriller 40": low-saturation metallic mid-gray (B 0.3~0.5) must read as a heavy
        // dark gray (white text), not pale light gray.
        let color = ArtworkColorMath.color(h: 0.58, s: 0.05, b: 0.38)
        let light = ArtworkColorTransformer.lightPage(from: RawArtworkColorAnalysis(color: color))

        #expect(!light.isLight, "mid-tone achromatic must be dark-adaptive")
        #expect(brightness(light.base) <= 0.30, "base should be dark gray, got \(brightness(light.base))")
        #expect(contrast(light.text1, on: light.base) >= 4.5, "white text contrast too low")
    }

    @Test(arguments: seeds)
    func darkBottomIsDeeperThanDarkTop(seed: (name: String, color: Color)) {
        let analysis = RawArtworkColorAnalysis(color: seed.color)
        let dark = ArtworkColorTransformer.darkPage(from: analysis)
        let topL = luminance(dark.top)
        let bottomL = luminance(dark.bottom)
        // Dark atmosphere should stabilize (get no lighter) toward the bottom.
        #expect(bottomL <= topL + 0.03, "\(seed.name): dark bottom is brighter than top")
    }

    @Test(arguments: seeds)
    func semanticTextHierarchyHasMonotonicEmphasis(seed: (name: String, color: Color)) {
        let analysis = RawArtworkColorAnalysis(color: seed.color)
        for palette in [ArtworkColorTransformer.lightPage(from: analysis),
                        ArtworkColorTransformer.darkPage(from: analysis)] {
            let c1 = contrast(palette.text1, on: palette.base)
            let c2 = contrast(palette.text2, on: palette.base)
            let c3 = contrast(palette.text3, on: palette.base)
            let c4 = contrast(palette.text4, on: palette.base)
            #expect(c1 >= c2 && c2 >= c3 && c3 >= c4, "\(seed.name): text emphasis is not monotonic \(c1) \(c2) \(c3) \(c4)")
        }
    }

    @Test
    func classificationRecognizesKeyFamilies() {
        let classOf: (Color) -> ArtworkColorClass = { RawArtworkColorAnalysis(color: $0).colorClass }
        #expect(classOf(.black) == .black)
        #expect(classOf(.white) == .white)
        #expect(classOf(Color(red: 0.92, green: 0.68, blue: 0.55)) == .portrait)
        #expect(classOf(Color(red: 0.85, green: 0.13, blue: 0.20)) == .saturated)
        #expect(classOf(Color(red: 1.00, green: 0.80, blue: 0.85)) == .pastel)
    }

    @Test
    func lightKeepsCoolHueIdentity() {
        // Regression: Immortal (blue/purple) must stay blue-purple in Light, not gray-lavender.
        let color = Color(red: 0.20, green: 0.12, blue: 0.60)
        let light = ArtworkColorTransformer.lightPage(from: RawArtworkColorAnalysis(color: color))

        let deg = hue(light.base) * 360.0
        #expect(deg >= 200.0 && deg <= 290.0, "Immortal light hue \(deg) outside blue/purple range")
        #expect(saturation(light.base) >= 0.20, "Immortal light saturation too low (lavender-gray)")
        let b = brightness(light.base)
        #expect(b >= 0.80 && b <= 0.90, "Immortal light brightness \(b) out of range")
    }

    @Test
    func lightGradientHasDepth() {
        // Regression: 5.0 [Acoustic] (rose/pink) gradient must descend in brightness
        // top→bottom while keeping the hue family — not a flat field.
        let color = Color(red: 0.91, green: 0.45, blue: 0.58)
        let light = ArtworkColorTransformer.lightPage(from: RawArtworkColorAnalysis(color: color))

        #expect(brightness(light.top) > brightness(light.bottom), "Light gradient has no top→bottom depth")
        #expect(brightness(light.bottom) <= 0.75 + 0.05, "Light bottom too bright (flat field)")
        #expect(saturation(light.bottom) > saturation(light.top), "Light bottom should deepen saturation")
    }

    @Test
    func darkKeepsChromaticHueIdentity() {
        // Regression: Jam(red/orange), 10CM(cyan), 5.0(pink), Immortal(blue/purple).
        let cases: [(String, Color)] = [
            ("jam-red-orange", Color(red: 0.90, green: 0.25, blue: 0.10)),
            ("10cm-cyan", Color(red: 0.55, green: 0.85, blue: 0.88)),
            ("5.0-pink", Color(red: 0.91, green: 0.45, blue: 0.58)),
            ("immortal-blue-purple", Color(red: 0.20, green: 0.12, blue: 0.60)),
        ]

        for (name, color) in cases {
            let analysis = RawArtworkColorAnalysis(color: color)
            let dark = ArtworkColorTransformer.darkPage(from: analysis)

            // Dark base must not collapse to a near-gray (saturation floor).
            let sat = saturation(dark.base)
            #expect(sat >= 0.40, "\(name): dark base saturation \(sat) too low (gray collapse)")

            // Hue must stay in the same family (allow minor wrap-around / pastel shifts).
            let rawHue = hue(color)
            let darkHue = hue(dark.base)
            #expect(hueDistance(rawHue, darkHue) <= 0.08, "\(name): hue drifted \(rawHue) → \(darkHue)")
        }
    }

    @Test
    func darkGradientKeepsSaturationTowardBottom() {
        // Immortal-like violet must keep its chroma (Apple Music S ≈ 44–50%) to the bottom,
        // never collapse to gray — "darker but not desaturated".
        let color = ArtworkColorMath.color(h: 250.0 / 360.0, s: 0.60, b: 0.55)
        let dark = ArtworkColorTransformer.darkPage(from: RawArtworkColorAnalysis(color: color))

        let baseSat = saturation(dark.base)
        let bottomSat = saturation(dark.bottom)
        #expect(baseSat >= 0.40, "base saturation \(baseSat)")
        #expect(bottomSat >= baseSat * 0.9, "bottom saturation \(bottomSat) collapsed vs base \(baseSat)")

        // Brightness curve mirrors Apple Music: top ~18%, mid ~26%, bottom ~13%.
        let h = hue(dark.base) * 360.0
        #expect(h >= 240.0 && h <= 260.0, "violet hue drifted \(h)")
    }

    @Test
    func playerPaletteIsAlwaysDark() {
        let brightRed = RawArtworkColorAnalysis(color: Color(red: 1.00, green: 0.20, blue: 0.20))
        let palette = ArtworkColorTransformer.player(from: brightRed)
        #expect(!palette.isLight)
        #expect(contrast(palette.text1, on: palette.base) >= 4.5)
    }

    // MARK: - Helpers

    private func contrast(_ foreground: Color, on background: Color) -> Double {
        guard let fg = ArtworkColorMath.srgb(foreground),
              let bg = ArtworkColorMath.srgb(background) else { return 0 }
        let l1 = ArtworkColorMath.relativeLuminance(fg.0, fg.1, fg.2)
        let l2 = ArtworkColorMath.relativeLuminance(bg.0, bg.1, bg.2)
        return ArtworkColorMath.contrastRatio(l1, l2)
    }

    private func luminance(_ color: Color) -> Double {
        guard let rgb = ArtworkColorMath.srgb(color) else { return 0 }
        return ArtworkColorMath.relativeLuminance(rgb.0, rgb.1, rgb.2)
    }

    private func hsb(_ color: Color) -> (h: Double, s: Double, b: Double) {
        ArtworkColorMath.hsb(color) ?? (0, 0, 0)
    }

    private func saturation(_ color: Color) -> Double { hsb(color).s }

    private func brightness(_ color: Color) -> Double { hsb(color).b }

    private func hue(_ color: Color) -> Double { hsb(color).h }

    /// Whether a seed is expected to take the dark-adaptive Light branch.
    private static func isDarkAdaptiveSeed(_ color: Color) -> Bool {
        let analysis = RawArtworkColorAnalysis(color: color)
        let hsb = ArtworkColorMath.hsb(color) ?? (0, 0, 0)
        let isDarkNeutral = analysis.isMostlyBlack
            || (hsb.b < ArtworkColorTuning.darkNeutralBrightnessThreshold
                && hsb.s < ArtworkColorTuning.darkNeutralSaturationThreshold)
        let isMidToneNeutral = hsb.s < ArtworkColorTuning.darkAdaptiveMidToneSaturationMax
            && hsb.b >= ArtworkColorTuning.darkAdaptiveMidToneBrightnessFloor
            && hsb.b < ArtworkColorTuning.darkAdaptiveMidToneBrightnessCeiling
        let isDeepChromatic = ArtworkColorTuning.isCoolHue(hsb.h)
            && hsb.b < ArtworkColorTuning.darkAdaptiveBrightnessThreshold
            && hsb.s > ArtworkColorTuning.darkAdaptiveSaturationThreshold
        return isDarkNeutral || isMidToneNeutral || isDeepChromatic
    }

    private func hueDistance(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 1)
        return min(d, 1 - d)
    }

    private func isAchromatic(_ color: Color) -> Bool {
        guard let rgb = ArtworkColorMath.srgb(color) else { return false }
        let delta = max(abs(rgb.0 - rgb.1), abs(rgb.1 - rgb.2), abs(rgb.0 - rgb.2))
        return delta < 0.01
    }
}
