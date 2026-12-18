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

/// Only the low-resolution blurred layer is cached. The sharp hero uses the existing image cache.
nonisolated final class ArtistPortraitTreatment: Sendable {
    let color: Color
    let navigationColor: Color
    let blurred: CGImage?

    init(color: Color, navigationColor: Color, blurred: CGImage?) {
        self.color = color
        self.navigationColor = navigationColor
        self.blurred = blurred
    }

    static func blur(_ image: CGImage) -> CGImage? {
        let scale = min(1, 256 / CGFloat(max(image.width, image.height)))
        let width = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let height = max(1, Int((CGFloat(image.height) * scale).rounded()))
        func bitmap() -> CGContext? {
            CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        }
        guard let source = bitmap(), let result = bitmap() else { return nil }
        source.interpolationQuality = .high
        source.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var src = vImage_Buffer(data: source.data, height: UInt(height), width: UInt(width), rowBytes: source.bytesPerRow)
        var dst = vImage_Buffer(data: result.data, height: UInt(height), width: UInt(width), rowBytes: result.bytesPerRow)
        let kernel = UInt32(max(width, height) / 12) | 1
        guard vImageTentConvolve_ARGB8888(&src, &dst, nil, 0, 0, kernel, kernel, nil,
                                          vImage_Flags(kvImageEdgeExtend)) == kvImageNoError else { return nil }
        return result.makeImage()
    }
}

nonisolated enum PastelField {
    /// A pastel sleeve is one *field*: its light, low-saturation pixels share a hue.
    /// Bright lettering on a wall, a mint window and a beige floor each pass the per-pixel
    /// test, but averaging them cancels their hues into a gray that no part of the artwork
    /// actually has. The field is therefore only accepted when its chromatic samples agree
    /// on a hue. 0.85 ≈ a 32° mean angular deviation; a single-hue sleeve scores ~0.97.
    private static let minimumHueCoherence = 0.85
    /// Below this share of chromatic weight the field is treated as neutral, not pastel.
    private static let chromaticShareForHueGate = 0.25

    static func detect(_ samples: [Sample]) -> RGB? {
        var sum = RGB(0, 0, 0), w = 0.0
        var lowSatBright = 0
        var hueVector = (x: 0.0, y: 0.0, weight: 0.0)
        for s in samples where s.isBorder || s.edgeWeight > 0.55 {
            let hsb = s.hsb
            guard hsb.s < 0.35, hsb.b >= 0.45, s.rgb.mean < 0.97 else { continue }
            lowSatBright += 1
            let weight = s.edgeWeight * (s.isBorder ? 1.5 : 1.0)
            sum = sum + s.rgb * weight
            w += weight
            // Achromatic pixels carry no reliable hue. A field that is only marginally
            // chromatic (a white sleeve with a stray logo) also keeps the previous behavior;
            // a white sleeve proper is handled by BorderStats before this runs.
            if hsb.s >= 0.06 {
                let angle = 2 * Double.pi * hsb.h
                hueVector.x += cos(angle) * weight
                hueVector.y += sin(angle) * weight
                hueVector.weight += weight
            }
        }
        guard w > 0, Double(lowSatBright) / Double(max(samples.count, 1)) > 0.12 else { return nil }
        if hueVector.weight >= chromaticShareForHueGate * w {
            let coherence = hypot(hueVector.x, hueVector.y) / hueVector.weight
            guard coherence >= minimumHueCoherence else { return nil }
        }
        let mean = sum / w
        let hsb = mean.hsb
        guard hsb.s < 0.40, hsb.b >= 0.45 else { return nil }
        guard mean.mean < 0.94 else { return nil }
        return mean
    }
}

nonisolated enum MidSilver {
    static func detect(_ samples: [Sample]) -> RGB? {
        var satSum = 0.0, lSum = 0.0, n = 0.0
        var midToneCount = 0.0
        var edgeSum = RGB(0, 0, 0), ew = 0.0
        for s in samples {
            let sat = s.rgb.saturation
            satSum += sat
            lSum += s.lab.L
            n += 1
            if sat < 0.14, s.lab.L >= 45, s.lab.L <= 88 { midToneCount += 1 }
            if s.isBorder || s.edgeWeight > 0.6, sat < 0.14, s.rgb.mean < 0.96 {
                edgeSum = edgeSum + s.rgb * s.edgeWeight
                ew += s.edgeWeight
            }
        }
        guard n > 0, midToneCount / n >= 0.35,
              satSum / n < 0.14, lSum / n >= 55, lSum / n <= 88, ew > 0 else { return nil }
        var hsb = (edgeSum / ew).hsb
        hsb.h = 0.58
        hsb.s = 0.03
        hsb.b = min(max(hsb.b, 0.72), 0.80)
        return RGB(hsb: hsb)
    }
}

nonisolated enum Skin {
    static func isSkinTone(_ rgb: RGB) -> Bool {
        let hsb = rgb.hsb
        let warm = hsb.h < 0.12 || hsb.h > 0.92
        return warm && hsb.s > 0.12 && hsb.s < 0.65 && hsb.b > 0.18 && hsb.b < 0.78
    }
}

nonisolated enum TextStops {
    static func colors(isLight: Bool) -> (Color, Color, Color, Color) {
        if isLight {
            return (
                Color(red: 0.08, green: 0.08, blue: 0.10),
                Color(red: 0.18, green: 0.18, blue: 0.20).opacity(0.92),
                Color(red: 0.28, green: 0.28, blue: 0.30).opacity(0.78),
                Color(red: 0.35, green: 0.35, blue: 0.38).opacity(0.62)
            )
        }
        return (
            Color(red: 0.98, green: 0.97, blue: 0.95),
            Color(red: 0.96, green: 0.95, blue: 0.93).opacity(0.86),
            Color(red: 0.94, green: 0.93, blue: 0.90).opacity(0.68),
            Color(red: 0.92, green: 0.91, blue: 0.88).opacity(0.50)
        )
    }
}
