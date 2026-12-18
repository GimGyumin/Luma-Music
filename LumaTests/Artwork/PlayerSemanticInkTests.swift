// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import SwiftUI
import Testing
@testable import Luma

/// The player's controls add a lightly tinted white to the live background
/// (`plusLighter`). They carry the artwork's hue and must read on every page.
struct PlayerSemanticInkTests {
    /// Composite as the renderer draws it: added for `plusLighter`, else source-over.
    private func composite(_ ink: Color, over page: Color, added: Bool) -> (Double, Double, Double) {
        let resolved = ink.resolve(in: EnvironmentValues())
        let p = ArtworkColorMath.srgb(page)!
        let a = Double(resolved.opacity)
        let c = (Double(resolved.red), Double(resolved.green), Double(resolved.blue))
        if added {
            return (min(1, p.0 + c.0 * a), min(1, p.1 + c.1 * a), min(1, p.2 + c.2 * a))
        }
        return (c.0 * a + p.0 * (1 - a), c.1 * a + p.1 * (1 - a), c.2 * a + p.2 * (1 - a))
    }

    private func contrast(_ ink: Color, over page: Color, added: Bool = true) -> Double {
        let mixed = composite(ink, over: page, added: added)
        let p = ArtworkColorMath.srgb(page)!
        return ArtworkColorMath.contrastRatio(
            ArtworkColorMath.relativeLuminance(mixed.0, mixed.1, mixed.2),
            ArtworkColorMath.relativeLuminance(p.0, p.1, p.2))
    }

    private func contrast(_ ink: Color, on rail: Color, over page: Color) -> Double {
        let resolved = ink.resolve(in: EnvironmentValues())
        let under = composite(rail, over: page, added: true)
        let mixed = composite(ink, over: Color(.sRGB, red: under.0, green: under.1, blue: under.2), added: true)
        let p = ArtworkColorMath.srgb(page)!
        #expect(resolved.opacity > 0)
        return ArtworkColorMath.contrastRatio(
            ArtworkColorMath.relativeLuminance(mixed.0, mixed.1, mixed.2),
            ArtworkColorMath.relativeLuminance(p.0, p.1, p.2))
    }

    /// The whole added strength of a filled slider stays Music's, not rail plus fill.
    @Test func filledSliderIsNotAddedTwice() {
        let palette = ImmersiveSliderPalette.make(background: Color(white: 0.4))
        func opacity(_ c: Color) -> Double { Double(c.resolve(in: EnvironmentValues()).opacity) }
        #expect(abs(opacity(palette.normalFill) + opacity(palette.track) - 0.50) < 0.01)
        #expect(abs(opacity(palette.volumeFill) + opacity(palette.volumeTrack) - 0.60) < 0.01)
    }

    /// Pages behind the controls (the Flow grade shades the lower half to ≤ ~0.47).
    static let pages: [Color] = [
        Color(white: 0.07), Color(white: 0.30), Color(white: 0.40),
        Color(.sRGB, red: 0.45, green: 0.20, blue: 0.18),
        Color(.sRGB, red: 0.15, green: 0.28, blue: 0.48),
        Color(.sRGB, red: 0.40, green: 0.42, blue: 0.18),
    ]

    @Test(arguments: pages)
    func controlsReadAndKeepThePageColour(page: Color) throws {
        let palette = ImmersiveSliderPalette.make(background: page)
        #expect(palette.blendMode == .plusLighter)
        // A fill is added on top of its rail.
        #expect(contrast(palette.normalFill, on: palette.track, over: page) >= 3)
        #expect(contrast(palette.volumeFill, on: palette.volumeTrack, over: page) >= 3)
        #expect(contrast(palette.icon, over: page) >= 3)
        #expect(contrast(palette.normalTime, over: page) >= 3)
        #expect(contrast(palette.track, over: page) >= 1.3)
        #expect(contrast(palette.normalFill, on: palette.track, over: page)
            > contrast(palette.track, over: page) + 1)
        #expect(contrast(palette.artist, over: page, added: false) >= 4.5)
        // Adding white keeps the page's channel order, so the hue stays the page's.
        let p = try #require(ArtworkColorMath.srgb(page))
        let fill = composite(palette.normalFill, over: page, added: true)
        if p.0 > p.2 + 0.05 { #expect(fill.0 >= fill.2) }
        if p.2 > p.0 + 0.05 { #expect(fill.2 >= fill.0) }
    }

    /// A white cover's pale page colour must not drive the controls to pure white.
    @Test func palePagesDoNotStrengthenTheInk() {
        let field = ImmersiveSliderPalette.make(background: Color(white: 0.40))
        for white in [0.57, 0.8, 1.0] {
            #expect(ImmersiveSliderPalette.make(background: Color(white: white)) == field)
        }
        for ink in [field.volumeFill, field.icon, field.activeControlFill, field.normalTime] {
            #expect(ink.resolve(in: EnvironmentValues()).opacity <= 0.62)
        }
    }

    /// Hue of an ink token in OKLCH, with its chroma.
    private func tone(_ color: Color) -> (chroma: Double, hue: Double) {
        let resolved = color.resolve(in: EnvironmentValues())
        let lab = ArtworkColorMath.oklab(Double(resolved.red), Double(resolved.green), Double(resolved.blue))
        return (hypot(lab.a, lab.b), atan2(lab.b, lab.a))
    }

    @Test(arguments: [(0.55, 0.10, 0.12), (0.12, 0.30, 0.70), (0.75, 0.62, 0.05),
                      (0.05, 0.40, 0.22), (0.42, 0.12, 0.60)])
    func controlsCarryTheArtworkHue(rgb: (Double, Double, Double)) {
        let tint = Color(.sRGB, red: rgb.0, green: rgb.1, blue: rgb.2)
        // A muted page must not hide the cover's colour.
        let palette = ImmersiveSliderPalette.make(background: Color(white: 0.2), tint: tint)
        let source = tone(tint)
        for ink in [palette.volumeFill, palette.normalFill, palette.icon, palette.activeControlFill,
                    palette.track, palette.artist] {
            let measured = tone(ink)
            #expect(measured.chroma > 0.008)
            #expect(abs(atan2(sin(measured.hue - source.hue), cos(measured.hue - source.hue))) < 0.3)
        }
        #expect(tone(palette.artist).chroma > tone(palette.volumeFill).chroma)
    }

    /// On a page that is already coloured, the added ink is neutral, as measured
    /// in Music: the page supplies the colour.
    @Test func saturatedPagesGetNeutralInk() {
        let page = Color(.sRGB, red: 94 / 255, green: 37 / 255, blue: 34 / 255)
        let palette = ImmersiveSliderPalette.make(background: page, tint: page)
        for ink in [palette.volumeFill, palette.icon, palette.activeControlFill] {
            #expect(tone(ink).chroma < 0.002)
        }
        #expect(tone(palette.artist).chroma > 0.05)
    }

    @Test(arguments: [0.05, 0.5, 1.0])
    func grayCoversKeepWhiteInk(white: Double) {
        let palette = ImmersiveSliderPalette.make(background: Color(white: 0.2), tint: Color(white: white))
        for ink in [palette.volumeFill, palette.icon, palette.activeControlFill, palette.pressedFill] {
            #expect(tone(ink).chroma < 0.002)
        }
    }

    @Test func darkInkUsesBlackWithNormalBlending() {
        let page = Color(white: 0.9)
        let palette = ImmersiveSliderPalette.make(background: page, usesDarkInk: true)
        #expect(palette.blendMode == .normal)
        let pressed = palette.pressedFill.resolve(in: EnvironmentValues())
        #expect(pressed.red < 0.05 && pressed.green < 0.05 && pressed.blue < 0.05)
        #expect(contrast(palette.artist, over: page, added: false) >= 4.5)
        #expect(contrast(palette.normalFill, over: page, added: false) >= 3)
    }
}
