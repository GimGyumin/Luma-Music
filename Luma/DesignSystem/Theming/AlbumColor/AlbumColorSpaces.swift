// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import CoreGraphics
import Accelerate
import Foundation
import SwiftUI

import UIKit

/// Apple Music–style multi-stop palette derived from album artwork.
///
/// The `background` here is the *raw artwork identity* seed. Appearance-specific
/// remapping (Light / Dark / player) happens later in `ArtworkColorTransformer`,
/// keeping the analysis independent of the display mode.

// MARK: - Color math

nonisolated struct RGB {
    var r: Double
    var g: Double
    var b: Double

    init(_ r: Double, _ g: Double, _ b: Double) {
        self.r = r; self.g = g; self.b = b
    }

    init(hsb: (h: Double, s: Double, b: Double)) {
        let h = hsb.h.truncatingRemainder(dividingBy: 1)
        let s = min(max(hsb.s, 0), 1)
        let v = min(max(hsb.b, 0), 1)
        let i = Int(h * 6)
        let f = h * 6 - Double(i)
        let p = v * (1 - s), q = v * (1 - f * s), t = v * (1 - (1 - f) * s)
        switch i % 6 {
        case 0: self.init(v, t, p)
        case 1: self.init(q, v, p)
        case 2: self.init(p, v, t)
        case 3: self.init(p, q, v)
        case 4: self.init(t, p, v)
        default: self.init(v, p, q)
        }
    }

    static let black = RGB(0, 0, 0)
    static let lightThemeWhite = RGB(0.97, 0.97, 0.975)

    var mean: Double { (r + g + b) / 3 }
    var maxChannel: Double { max(r, max(g, b)) }
    var minChannel: Double { min(r, min(g, b)) }
    var saturation: Double {
        let mx = maxChannel
        guard mx > 1e-6 else { return 0 }
        return (mx - minChannel) / mx
    }

    var relativeLuminance: Double {
        func lin(_ c: Double) -> Double {
            c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    var hsb: (h: Double, s: Double, b: Double) {
        let mx = maxChannel, mn = minChannel, d = mx - mn
        var h = 0.0
        if d > 1e-6 {
            if mx == r { h = ((g - b) / d).truncatingRemainder(dividingBy: 6) }
            else if mx == g { h = (b - r) / d + 2 }
            else { h = (r - g) / d + 4 }
            h /= 6
            if h < 0 { h += 1 }
        }
        return (h, mx <= 1e-6 ? 0 : d / mx, mx)
    }

    var lab: LAB {
        Self.lab(linearRed: Self.linearSRGB(r), green: Self.linearSRGB(g), blue: Self.linearSRGB(b))
    }

    static func linearSRGB(_ channel: Double) -> Double {
        channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
    }

    static func lab(linearRed R: Double, green G: Double, blue B: Double) -> LAB {
        let x = (R * 0.4124564 + G * 0.3575761 + B * 0.1804375) / 0.95047
        let y = (R * 0.2126729 + G * 0.7151522 + B * 0.0721750)
        let z = (R * 0.0193339 + G * 0.1191920 + B * 0.9503041) / 1.08883
        func f(_ t: Double) -> Double {
            t > 0.008856 ? pow(t, 1.0 / 3.0) : (7.787 * t + 16.0 / 116.0)
        }
        let fx = f(x), fy = f(y), fz = f(z)
        return LAB(L: 116 * fy - 16, a: 500 * (fx - fy), b: 200 * (fy - fz))
    }

    var oklab: (L: Double, a: Double, b: Double) {
        func lin(_ c: Double) -> Double {
            c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let rl = lin(r), gl = lin(g), bl = lin(b)
        let l = 0.4122214708 * rl + 0.5363325363 * gl + 0.0514459929 * bl
        let m = 0.2119034982 * rl + 0.6806995451 * gl + 0.1073969566 * bl
        let s = 0.0883024619 * rl + 0.2817188376 * gl + 0.6299787005 * bl
        let l_ = cbrt(l), m_ = cbrt(m), s_ = cbrt(s)
        return (
            L: 0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_,
            a: 1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_,
            b: 0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_
        )
    }

    var color: Color {
        Color(red: min(max(r, 0), 1), green: min(max(g, 0), 1), blue: min(max(b, 0), 1))
    }

    var packed: Int {
        (Int(min(max(r, 0), 1) * 255) << 16)
            | (Int(min(max(g, 0), 1) * 255) << 8)
            | Int(min(max(b, 0), 1) * 255)
    }

    static func + (a: RGB, b: RGB) -> RGB { RGB(a.r + b.r, a.g + b.g, a.b + b.b) }
    static func - (a: RGB, b: RGB) -> RGB { RGB(a.r - b.r, a.g - b.g, a.b - b.b) }
    static func * (a: RGB, s: Double) -> RGB { RGB(a.r * s, a.g * s, a.b * s) }
    static func / (a: RGB, s: Double) -> RGB { RGB(a.r / s, a.g / s, a.b / s) }
}

nonisolated struct LAB {
    var L: Double
    var a: Double
    var b: Double

    static func distance2(_ x: LAB, _ y: LAB) -> Double {
        let dL = x.L - y.L, da = x.a - y.a, db = x.b - y.b
        return dL * dL + da * da + db * db
    }
}
