// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import Foundation

/// Quantized sRGB, matching the web theme's integer-channel boundaries.
nonisolated struct AlbumThemeRGB: Hashable, Sendable {
    let red: Int
    let green: Int
    let blue: Int

    init(red: Double, green: Double, blue: Double) {
        func channel(_ value: Double) -> Int {
            value.isFinite ? Int(min(255, max(0, value)).rounded()) : 0
        }
        self.red = channel(red)
        self.green = channel(green)
        self.blue = channel(blue)
    }

    init(packed: Int) {
        red = (packed >> 16) & 255
        green = (packed >> 8) & 255
        blue = packed & 255
    }

    init?(hex: String) {
        let trimmed = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = trimmed.hasPrefix("#") ? trimmed.dropFirst() : Substring(trimmed)
        guard digits.utf8.count == 6, digits.utf8.allSatisfy({
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }), let packed = Int(digits, radix: 16) else { return nil }
        self.init(packed: packed)
    }

    var packed: Int { red << 16 | green << 8 | blue }
    static let black = Self(packed: 0)
    static let white = Self(packed: 0xffffff)

    private static func linear(_ channel: Int, cutoff: Double = 0.04045) -> Double {
        let value = Double(channel) / 255
        return value <= cutoff ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    var themeLuminance: Double {
        let value = 0.2224951982 * Self.linear(red, cutoff: 0.03928)
            + 0.7168950438 * Self.linear(green, cutoff: 0.03928)
            + 0.0606097579 * Self.linear(blue, cutoff: 0.03928)
        return (value * 1_000).rounded() / 1_000
    }

    var relativeLuminance: Double {
        0.2126 * Self.linear(red) + 0.7152 * Self.linear(green) + 0.0722 * Self.linear(blue)
    }

    func contrast(on background: Self) -> Double {
        let a = relativeLuminance, b = background.relativeLuminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    var oklch: AlbumOKLCH {
        let r = Self.linear(red), g = Self.linear(green), b = Self.linear(blue)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let lightness = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let yellowBlue = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        return .init(lightness: lightness, chroma: hypot(a, yellowBlue), hue: atan2(yellowBlue, a) * 180 / .pi)
    }

    func mixed(with other: Self, fraction: Double) -> Self {
        let amount = fraction.isFinite ? min(1, max(0, fraction)) : 0
        func blend(_ base: Int, _ top: Int) -> Double {
            Double(base) + Double(top - base) * amount
        }
        return .init(red: blend(red, other.red), green: blend(green, other.green), blue: blend(blue, other.blue))
    }

    /// Adds the same amount to every channel: the page's own chroma (max − min) survives,
    /// so a warm ink stays warm while it gets lighter.
    func adding(_ amount: Int) -> Self {
        .init(red: Double(red + amount), green: Double(green + amount), blue: Double(blue + amount))
    }

    /// Raises an ink until it clears a contrast floor **by adding neutral light**.
    ///
    /// Walking it toward white is right for a neutral page, but on a warm page it drains the
    /// hue: the metadata bar came out as a plain gray. Apple's metadata ink on `#3D2813`
    /// measures `#A39382` — page + 0x67, same hue — at about 4.5:1.
    func liftedToContrast(on surface: Self, minimum: Double) -> Self {
        guard contrast(on: surface) < minimum else { return self }
        var low = 0, high = 255
        var result = self
        while low <= high {
            let amount = (low + high) / 2
            let candidate = adding(amount)
            if candidate.contrast(on: surface) >= minimum {
                result = candidate
                high = amount - 1
            } else {
                low = amount + 1
            }
        }
        return result
    }

    func blended(with overlay: Self, alpha: Double = 1, multiply: Bool) -> Self {
        let overlay = mixed(with: overlay, fraction: alpha)
        func blend(_ base: Int, _ top: Int) -> Double {
            multiply ? Double(base * top) / 255 : Double(base + top)
        }
        return .init(red: blend(red, overlay.red), green: blend(green, overlay.green), blue: blend(blue, overlay.blue))
    }

    func subtracting(_ amount: Double) -> Self {
        .init(red: Double(red) - amount, green: Double(green) - amount, blue: Double(blue) - amount)
    }

    /// A separator is a tint of the page, not a light source.
    ///
    /// Compositing white over the page raises every channel by the same amount, which keeps
    /// the absolute chroma but drops saturation — and the doubled surface tint pushed the
    /// rule to near-white (`#BEB19E` on a `#544D43` page, 3.96:1). Apple's rules on a brown
    /// page (`#3D2813`) measure `#73583D`: the page's hue, its chroma, lightness lifted
    /// ~0.18 in OKLab, about 2.1:1. That is what `oklch` + a lightness offset reproduces.
    /// A pure-black page has no lightness to lift from, so the rule also keeps a floor —
    /// Apple's rules on near-black artwork sit at `#2C2C2E`, not at `#121212`.
    func separator(isLight: Bool) -> Self {
        let base = oklch
        let lightness = isLight
            ? base.lightness - Self.lightSeparatorLift
            : max(base.lightness + Self.darkSeparatorLift, Self.darkSeparatorFloor)
        return AlbumOKLCH(lightness: lightness, chroma: base.chroma, hue: base.hue).rgb
    }

    /// OKLab lightness offset for a rule on a dark page (Apple: 2.1:1) and a light one (~1.3:1).
    private static let darkSeparatorLift = 0.18
    private static let lightSeparatorLift = 0.10
    /// A rule is still a rule on a black page.
    private static let darkSeparatorFloor = 0.28
}

nonisolated struct AlbumOKLCH: Equatable, Sendable {
    let lightness: Double
    let chroma: Double
    let hue: Double

    init(lightness: Double, chroma: Double, hue: Double) {
        self.lightness = lightness.isFinite ? min(1, max(0, lightness)) : 0
        self.chroma = chroma.isFinite && chroma > 0.0000001 ? min(chroma, 1) : 0
        let degrees = hue.isFinite ? hue.truncatingRemainder(dividingBy: 360) : 0
        self.hue = self.chroma == 0 ? 0 : (degrees < 0 ? degrees + 360 : degrees)
    }

    var rgb: AlbumThemeRGB {
        let theta = hue * .pi / 180
        let a = chroma * cos(theta), b = chroma * sin(theta)
        let lRoot = lightness + 0.3963377774 * a + 0.2158037573 * b
        let mRoot = lightness - 0.1055613458 * a - 0.0638541728 * b
        let sRoot = lightness - 0.0894841775 * a - 1.2914855480 * b
        let l = lRoot * lRoot * lRoot, m = mRoot * mRoot * mRoot, s = sRoot * sRoot * sRoot
        func encode(_ channel: Double) -> Double {
            let value = min(1, max(0, channel))
            return (value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055) * 255
        }
        return .init(
            red: encode(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
            green: encode(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
            blue: encode(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)
        )
    }
}

nonisolated struct ArtworkVisualEffects: Equatable, Sendable {
    let contrastGradientOpacity: Double
    let shadowOpacity: Double
    let baseBorderOpacity: Double
    let refractionBorderOpacity: Double
    let sheenOverlayOpacity: Double

    init(luminance: Double, lightness: Double, isLight: Bool) {
        let contrast = Self.map(lightness, from: 0.02, to: 0.09, power: 2, easeOut: true, mirror: true)
        contrastGradientOpacity = max(0, contrast - (isLight ? 0.07 : 0))
        shadowOpacity = Self.map(lightness, from: 0.15, to: 0.73, power: 0.28, invert: true)
        let border = Self.map(luminance, from: 0.04, to: 0.10, reverse: true)
        baseBorderOpacity = max(0, border - (isLight ? 0.025 : 0))
        refractionBorderOpacity = Self.map(luminance, from: 0.38, to: 0.60)
        sheenOverlayOpacity = Self.map(luminance, from: 0.08, to: 0.14)
    }

    private static func map(_ input: Double, from lower: Double, to upper: Double, power: Double = 1,
                            easeOut: Bool = false, reverse: Bool = false, mirror: Bool = false, invert: Bool = false) -> Double {
        var position = min(1, max(0, input))
        if reverse { position = 1 - position }
        if mirror { position = 1 - abs(2 * position - 1) }
        let eased = easeOut ? 1 - pow(1 - position, power) : pow(position, power)
        return lower + (upper - lower) * (invert ? 1 - eased : eased)
    }
}

nonisolated struct AlbumTheme: Equatable, Sendable {
    struct Ink: Equatable, Sendable {
        let primary: AlbumThemeRGB
        let secondary: AlbumThemeRGB
        let tertiary: AlbumThemeRGB
        let divider: AlbumThemeRGB
    }

    struct Content: Equatable, Sendable {
        let uncorrectedInk: Ink
        let ink: Ink
        let shelfInk: Ink
        let controlBackgroundColor: AlbumThemeRGB
        let controlForegroundColor: AlbumThemeRGB
        let circleBackground: AlbumThemeRGB
        let circleForeground: AlbumThemeRGB
    }

    let originalBackgroundColor: AlbumThemeRGB
    let adjustedBackgroundColor: AlbumThemeRGB
    let content: Content
    var uncorrectedInk: Ink { content.uncorrectedInk }
    var ink: Ink { content.ink }
    var shelfInk: Ink { content.shelfInk }
    let shelfBackgroundColor: AlbumThemeRGB
    var controlBackgroundColor: AlbumThemeRGB { content.controlBackgroundColor }
    let isLightLayout: Bool
    var isDarkLayout: Bool { !isLightLayout }
    let originalLuminance: Double
    let adjustedOKLCHLightness: Double
    let artworkVisualEffects: ArtworkVisualEffects
}

nonisolated enum AlbumThemeEngine {
    enum SystemColors: Hashable, Sendable { case apple, browser }
    struct Appearance: Hashable, Sendable {
        let isLight: Bool
        var increaseContrast = false
        var reduceTransparency = false
        var reduceMotion = false
        var usesCatalogBackground = false
    }

    /// Bumped whenever the theme math changes: separators are now OKLab lightness lifts of
    /// the page itself rather than a doubled additive tint (which produced a near-white rule),
    /// and dark-page ink floors lift with neutral light instead of white.
    static let version = 5
    /// Measured from the artwork's own bottom edge toward its top.
    static let tallMask = [0, 2, 8, 18, 33, 52, 75, 100, 128, 155, 180, 203, 222, 237, 247, 253, 255]
        .enumerated().map { (location: Double($0.offset * 3) / 100, opacity: Double($0.element) / 255) }

    static func make(from source: AlbumThemeRGB, appearance: Appearance, systemColors: SystemColors = .apple) -> AlbumTheme {
        let originalLuminance = source.themeLuminance
        let usesOriginalBackground = appearance.isLight && appearance.usesCatalogBackground
        let isLight = usesOriginalBackground
            ? AlbumThemeRGB.black.contrast(on: source) >= AlbumThemeRGB.white.contrast(on: source)
            : lightLayout(originalLuminance: originalLuminance, appearance: appearance)
        let background = usesOriginalBackground ? source : adjustedBackground(from: source,
            lightAppearance: appearance.isLight, lightLayout: isLight)
        let shelf = background.subtracting(255 * 0.04)
        let lightness = background.oklch.lightness
        let content = contentColors(background: background, shelf: shelf, isLightLayout: isLight,
                                    increaseContrast: appearance.increaseContrast, systemColors: systemColors)
        return .init(originalBackgroundColor: source, adjustedBackgroundColor: background, content: content,
                     shelfBackgroundColor: shelf, isLightLayout: isLight, originalLuminance: originalLuminance,
                     adjustedOKLCHLightness: lightness,
                     artworkVisualEffects: .init(luminance: originalLuminance, lightness: lightness, isLight: isLight))
    }

    private static func adjustedBackground(from source: AlbumThemeRGB, lightAppearance: Bool,
                                           lightLayout: Bool) -> AlbumThemeRGB {
        let original = source.oklch
        let corrected: AlbumOKLCH
        if lightAppearance {
            let saturated = original.chroma > 0.13
            corrected = .init(lightness: max(0.18, saturated ? original.lightness / (1 + 0.11 * original.lightness) : original.lightness),
                              chroma: saturated ? original.chroma / (1 + 0.9 * original.chroma) : original.chroma,
                              hue: original.hue)
        } else {
            corrected = .init(lightness: min(original.lightness, 0.30), chroma: min(original.chroma, 0.125), hue: original.hue)
        }
        let initial = corrected.rgb
        let adjustedLuminance = initial.themeLuminance
        return lightAppearance && !lightLayout && adjustedLuminance > 0.15
            ? initial.subtracting(adjustedLuminance * 0.25 * 255) : initial
    }

    /// Uses the original artwork to choose ink while keeping the caller's existing surfaces.
    static func contentColors(original: AlbumThemeRGB, background: AlbumThemeRGB, shelf: AlbumThemeRGB,
                              appearance: Appearance) -> AlbumTheme.Content {
        contentColors(background: background, shelf: shelf,
                      isLightLayout: lightLayout(originalLuminance: original.themeLuminance, appearance: appearance),
                      increaseContrast: appearance.increaseContrast, systemColors: .apple)
    }

    /// Header roles over full-bleed artwork. Use the resolved canvas and its existing title ink.
    static func immersiveHeaderColors(
        background: AlbumThemeRGB, primary: AlbumThemeRGB, increaseContrast: Bool
    ) -> (metadata: AlbumThemeRGB, circle: AlbumThemeRGB, circleInk: AlbumThemeRGB) {
        let circle = background.mixed(with: primary, fraction: 0.09)
        let metadata = background.mixed(with: primary, fraction: 0.70)
        return (
            readable(metadata, on: background, minimum: increaseContrast ? 7 : 4.5,
                     preferred: primary, canChangePolarity: increaseContrast),
            circle,
            readable(primary, on: circle, minimum: increaseContrast ? 4.5 : 3,
                     preferred: primary, canChangePolarity: increaseContrast)
        )
    }

    private static func lightLayout(originalLuminance: Double, appearance: Appearance) -> Bool {
        appearance.isLight && originalLuminance > 0.43
    }

    private static func contentColors(background: AlbumThemeRGB, shelf: AlbumThemeRGB, isLightLayout isLight: Bool,
                                      increaseContrast: Bool, systemColors: SystemColors) -> AlbumTheme.Content {
        let primary: AlbumThemeRGB = isLight ? .black : .white
        let inverse: AlbumThemeRGB = isLight ? .white : .black
        let secondary = isLight ? 0x808080 : (systemColors == .apple ? 0x7c7c7c : 0xa1a1a6)
        let tertiary = isLight ? 0xc6c6c6 : (systemColors == .apple ? 0x414141 : 0x6e6e73)
        let raw = AlbumTheme.Ink(primary: primary,
            secondary: background.blended(with: .init(packed: secondary), multiply: isLight),
            tertiary: background.blended(with: .init(packed: tertiary), multiply: isLight),
            divider: background.separator(isLight: isLight))
        let bodyMinimum = increaseContrast ? 7.0 : 4.5
        func readableInk(_ color: AlbumThemeRGB, on surface: AlbumThemeRGB, minimum: Double) -> AlbumThemeRGB {
            // On a dark page the ink is a lighter tint of the page, so lifting it with neutral
            // light keeps the hue; on a light page it is a darker tint, where mixing toward
            // black is proportional and keeps the hue already.
            isLight
                ? readable(color, on: surface, minimum: minimum, preferred: primary, canChangePolarity: increaseContrast)
                : color.liftedToContrast(on: surface, minimum: minimum)
        }
        func ink(on surface: AlbumThemeRGB) -> AlbumTheme.Ink {
            // A dark page normally keeps white primary ink even when black measures better
            // (the artwork's own contrast identity). Increase Contrast is an explicit request
            // for legibility, and white cannot be lifted above white: if it cannot reach the
            // raised floor, let the higher-contrast polarity win instead of returning the same
            // 3.25:1 pair the normal setting already shows.
            let primaryInk: AlbumThemeRGB
            if !isLight, increaseContrast {
                let lifted = raw.primary.liftedToContrast(on: surface, minimum: bodyMinimum)
                primaryInk = lifted.contrast(on: surface) >= bodyMinimum
                    ? lifted
                    : readable(raw.primary, on: surface, minimum: bodyMinimum,
                               preferred: raw.primary, canChangePolarity: true)
            } else {
                primaryInk = readableInk(raw.primary, on: surface, minimum: bodyMinimum)
            }
            return .init(primary: primaryInk,
                         secondary: readableInk(raw.secondary, on: surface, minimum: bodyMinimum),
                         tertiary: readableInk(raw.tertiary, on: surface, minimum: bodyMinimum),
                         divider: increaseContrast ? readableInk(raw.divider, on: surface, minimum: 3) : raw.divider)
        }
        let circleBase = background.blended(with: .init(packed: isLight ? 0xe8e8e8 : 0x232323), multiply: isLight)
        let circle = increaseContrast ? circleBase
            : readable(circleBase, on: primary, minimum: 3, preferred: inverse, canChangePolarity: false)
        return .init(uncorrectedInk: raw, ink: ink(on: background), shelfInk: ink(on: shelf),
                     controlBackgroundColor: primary,
                     controlForegroundColor: readable(background, on: primary, minimum: bodyMinimum,
                                                      preferred: inverse, canChangePolarity: false),
                     circleBackground: circle,
                     circleForeground: readableInk(primary, on: circle, minimum: increaseContrast ? 4.5 : 3))
    }

    private static func readable(_ ink: AlbumThemeRGB, on surface: AlbumThemeRGB, minimum: Double,
                                 preferred: AlbumThemeRGB, canChangePolarity: Bool) -> AlbumThemeRGB {
        guard ink.contrast(on: surface) < minimum else { return ink }
        let opposite: AlbumThemeRGB = preferred == .white ? .black : .white
        let endpoint = canChangePolarity && preferred.contrast(on: surface) < minimum
            && opposite.contrast(on: surface) > preferred.contrast(on: surface) ? opposite : preferred
        guard endpoint.contrast(on: surface) >= minimum else { return endpoint }
        var low = 0.0, high = 1.0
        var result = endpoint
        for _ in 0..<10 {
            let fraction = (low + high) / 2
            let candidate = ink.mixed(with: endpoint, fraction: fraction)
            if candidate.contrast(on: surface) >= minimum {
                result = candidate
                high = fraction
            } else {
                low = fraction
            }
        }
        return result
    }
}

actor AlbumThemeCache {
    nonisolated struct Key: Hashable, Sendable {
        let albumIdentity: String
        let displayedArtwork: String
        let paletteArtwork: String
        let displayedTemplate: String
        let paletteTemplate: String
        let artworkVersion: Int
        let background: AlbumThemeRGB
        let appearance: AlbumThemeEngine.Appearance
        let algorithmVersion = AlbumThemeEngine.version
    }

    static let shared = AlbumThemeCache()
    private var values = CostBoundedCache<Key, AlbumTheme>(countLimit: 96, costLimit: 96)

    func theme(for key: Key) -> AlbumTheme {
        if let cached = values.value(forKey: key) { return cached }
        let theme = AlbumThemeEngine.make(from: key.background, appearance: key.appearance)
        values.insert(theme, forKey: key, cost: 1)
        return theme
    }
}
