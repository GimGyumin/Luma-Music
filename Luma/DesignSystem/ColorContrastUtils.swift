// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// WCAG 2.1 contrast helpers: picking a readable accent shade or black/white control for a given
/// background, and the relative-luminance / contrast-ratio maths behind those choices.
extension LumaColors {
    /// Accent ink for dark backgrounds and its precomputed relative luminance.
    private static let accentInkOnDark = Color(hex: "#93CCFA")
    private static let accentInkOnDarkLuminance: Double = 0.508
    /// Accent ink for light backgrounds and its precomputed relative luminance.
    private static let accentInkOnLight = Color(hex: "#1670B8")
    private static let accentInkOnLightLuminance: Double = 0.102
    static let contrastThreshold: Double = 3.0

    /// The accent shade to draw on `background`: whichever of the two reaches `contrastThreshold`. If both
    /// do, the background's luminance decides (above 0.179 takes the dark ink). If neither does, or the
    /// background can't be measured, the dark ink is used.
    static func accentForeground(on background: Color) -> Color {
        guard let backgroundLuminance = sRGBLuminance(of: background) else { return accentInkOnLight }
        let lightInkReads = contrastRatio(backgroundLuminance, accentInkOnDarkLuminance) >= contrastThreshold
        let darkInkReads = contrastRatio(backgroundLuminance, accentInkOnLightLuminance) >= contrastThreshold
        switch (lightInkReads, darkInkReads) {
        case (true, false):
            return accentInkOnDark
        case (true, true):
            return backgroundLuminance > 0.179 ? accentInkOnLight : accentInkOnDark
        case (false, _):
            return accentInkOnLight
        }
    }

    /// `true` when white contrasts more with `background` than black does (so a dark cover gets a white
    /// control); `false` otherwise, including when the colour can't be measured.
    static func prefersLightControl(on background: Color) -> Bool {
        guard let backgroundLuminance = sRGBLuminance(of: background) else { return false }
        let againstWhite = contrastRatio(backgroundLuminance, 1)
        let againstBlack = contrastRatio(backgroundLuminance, 0)
        return againstWhite > againstBlack
    }

    /// Colours for the album / playlist Play button. The capsule is always plain white or black; the label
    /// uses `labelTint` (a cover colour) when it is readable on that capsule, otherwise the opposite of the fill.
    static func heroButtonVariant(
        on dominantColor: Color,
        labelTint: Color? = nil
    ) -> (background: Color, foreground: Color) {
        let whiteFill = prefersLightControl(on: dominantColor)
        let fill: Color = whiteFill ? .white : .black
        if let labelTint, meetsContrast(labelTint, on: fill) {
            return (background: fill, foreground: labelTint)
        }
        return (background: fill, foreground: whiteFill ? .black : .white)
    }

    /// Whether `foreground` has enough WCAG contrast against `background`.
    static func meetsContrast(_ foreground: Color, on background: Color, minimum: Double = 3.0) -> Bool {
        guard let foregroundLuminance = sRGBLuminance(of: foreground),
              let backgroundLuminance = sRGBLuminance(of: background) else { return false }
        return contrastRatio(foregroundLuminance, backgroundLuminance) >= minimum
    }

    // MARK: - WCAG 2.1 luminance

    /// Relative luminance of an sRGB colour, or `nil` if UIKit can't read it as RGB.
    static func sRGBLuminance(of color: Color) -> Double? {
        guard let channels = color.rgbComponents else { return nil }
        let red = linearized(channels.red)
        let green = linearized(channels.green)
        let blue = linearized(channels.blue)
        return 0.2126 * red + 0.7152 * green + 0.0722 * blue
    }

    /// `(L1 + 0.05) / (L2 + 0.05)` with L1 the brighter of the two luminances.
    static func contrastRatio(_ a: Double, _ b: Double) -> Double {
        let brighter = max(a, b)
        let dimmer = min(a, b)
        return (brighter + 0.05) / (dimmer + 0.05)
    }

    /// Undoes the sRGB transfer curve for one channel.
    private static func linearized(_ channel: Double) -> Double {
        if channel <= 0.04045 {
            return channel / 12.92
        }
        return pow((channel + 0.055) / 1.055, 2.4)
    }
}
