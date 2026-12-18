// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import SwiftUI

/// The colours of a playback card, derived from the very cover the widget draws,
/// so the card can never disagree with its artwork or arrive later than it.
///
/// Measured on the reference screenshots (dark appearance): the card keeps the
/// sleeve's hue at about half its chroma, OKLab lightness 0.45 at the top and
/// 0.41 at the bottom; secondary text is a light tint of the same hue.
nonisolated struct WidgetArtworkPalette: Equatable, Sendable {
    let top: Color
    let bottom: Color
    let secondary: Color

    /// Used without artwork and for black-and-white covers.
    static let neutral = WidgetArtworkPalette(
        top: Color(.sRGB, red: 0x3A / 255, green: 0x3A / 255, blue: 0x3A / 255),
        bottom: Color(.sRGB, red: 0x21 / 255, green: 0x21 / 255, blue: 0x21 / 255),
        secondary: .white.opacity(0.66))

    init(top: Color, bottom: Color, secondary: Color) {
        self.top = top
        self.bottom = bottom
        self.secondary = secondary
    }

    init(image: PlatformImage?) {
        let cgImage = image?.cgImage
        guard let cgImage, let accent = Self.dominant(in: cgImage) else {
            self = .neutral
            return
        }
        let chroma = min(0.112, max(0.03, accent.chroma * 0.5))
        top = Self.color(lightness: 0.45, chroma: chroma, hue: accent.hue)
        bottom = Self.color(lightness: 0.41, chroma: min(0.118, chroma * 1.08), hue: accent.hue)
        secondary = Self.color(lightness: 0.85, chroma: min(0.065, accent.chroma * 0.35), hue: accent.hue)
    }

    /// The most prominent colourful hue: 24 hue bins weighted by chroma, so a
    /// vivid sleeve wins over its black or white lettering. Nil when less than a
    /// twentieth of the cover is colourful.
    static func dominant(in image: CGImage) -> (hue: Double, chroma: Double)? {
        let side = 36
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { storage -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: storage.baseAddress, width: side, height: side,
                      bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        let bins = 24
        var weight = [Double](repeating: 0, count: bins)
        var sumA = [Double](repeating: 0, count: bins)
        var sumB = [Double](repeating: 0, count: bins)
        var sumChroma = [Double](repeating: 0, count: bins)
        var count = [Int](repeating: 0, count: bins)
        var colourful = 0
        for offset in stride(from: 0, to: pixels.count, by: 4) where pixels[offset + 3] > 127 {
            let lab = oklab(Double(pixels[offset]) / 255, Double(pixels[offset + 1]) / 255,
                            Double(pixels[offset + 2]) / 255)
            let chroma = hypot(lab.a, lab.b)
            guard chroma > 0.045, lab.L > 0.2, lab.L < 0.95 else { continue }
            colourful += 1
            let turn = atan2(lab.b, lab.a) / (2 * .pi)
            let bin = min(bins - 1, Int((turn < 0 ? turn + 1 : turn) * Double(bins)))
            weight[bin] += chroma
            sumA[bin] += lab.a
            sumB[bin] += lab.b
            sumChroma[bin] += chroma
            count[bin] += 1
        }
        guard colourful * 20 >= side * side else { return nil }
        func neighbourhood(_ values: [Double], _ bin: Int) -> Double {
            values[(bin + bins - 1) % bins] + values[bin] + values[(bin + 1) % bins]
        }
        guard let best = (0..<bins).max(by: { neighbourhood(weight, $0) < neighbourhood(weight, $1) }) else { return nil }
        let members = count[(best + bins - 1) % bins] + count[best] + count[(best + 1) % bins]
        guard members > 0 else { return nil }
        return (atan2(neighbourhood(sumB, best), neighbourhood(sumA, best)),
                neighbourhood(sumChroma, best) / Double(members))
    }

    static func oklab(_ r: Double, _ g: Double, _ b: Double) -> (L: Double, a: Double, b: Double) {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let r = linear(r), g = linear(g), b = linear(b)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    static func color(lightness: Double, chroma: Double, hue: Double) -> Color {
        func cube(_ v: Double) -> Double { v * v * v }
        let a = chroma * cos(hue), b = chroma * sin(hue)
        let l = cube(lightness + 0.3963377774 * a + 0.2158037573 * b)
        let m = cube(lightness - 0.1055613458 * a - 0.0638541728 * b)
        let s = cube(lightness - 0.0894841775 * a - 1.2914855480 * b)
        func encoded(_ v: Double) -> Double {
            let c = min(1, max(0, v))
            return c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055
        }
        return Color(.sRGB,
                     red: encoded(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
                     green: encoded(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
                     blue: encoded(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s))
    }
}
