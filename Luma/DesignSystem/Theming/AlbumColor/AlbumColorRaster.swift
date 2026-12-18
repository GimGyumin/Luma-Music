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

// MARK: - Raster

nonisolated struct Raster {
    let size: Int
    let pixels: [UInt8] // RGBA
    private static let linearChannel = (0...255).map { RGB.linearSRGB(Double($0) / 255) }

    static func make(from image: CGImage, size: Int) -> Raster? {
        let bpp = 4
        var pixels = [UInt8](repeating: 0, count: size * size * bpp)
        let didDraw = pixels.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(
                data: buffer.baseAddress,
                width: size,
                height: size,
                bitsPerComponent: 8,
                bytesPerRow: size * bpp,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
            return true
        }
        return didDraw ? Raster(size: size, pixels: pixels) : nil
    }

    func rgb(x: Int, y: Int) -> RGB? {
        let i = (y * size + x) * 4
        guard let color = ArtworkPixelMath.straightColor(
            red: pixels[i], green: pixels[i + 1], blue: pixels[i + 2], alpha: pixels[i + 3]
        ) else { return nil }
        return RGB(color.red, color.green, color.blue)
    }

    func lab(x: Int, y: Int, rgb: RGB) -> LAB {
        let index = (y * size + x) * 4
        guard pixels[index + 3] == 255 else { return rgb.lab }
        return RGB.lab(linearRed: Self.linearChannel[Int(pixels[index])],
                       green: Self.linearChannel[Int(pixels[index + 1])],
                       blue: Self.linearChannel[Int(pixels[index + 2])])
    }
}

// MARK: - Border stats (Step 1)

nonisolated struct BorderStats {
    let mean: RGB
    let meanBrightness: Double
    let darkRatio: Double
    let nearWhiteRatio: Double
    let brightRatio: Double
    let cornerWhiteRatio: Double
    let topDarkRatio: Double
    let bottomDarkRatio: Double
    let labSpread: Double
    let maxDelta: Double

    var isMostlyWhite: Bool {
        if nearWhiteRatio >= 0.80 { return true }
        if brightRatio >= 0.80 { return true }
        // A dark portrait or a title stripe can occupy one side of a white sleeve.
        // Do not average those two fields into a nonexistent silver background.
        if nearWhiteRatio >= 0.55 && cornerWhiteRatio >= 0.45 && darkRatio < 0.45 { return true }
        if cornerWhiteRatio >= 0.75 && nearWhiteRatio >= 0.60 { return true }
        if cornerWhiteRatio >= 0.65 && meanBrightness >= 0.92 { return true }
        if nearWhiteRatio >= 0.65 && meanBrightness >= 0.93 { return true }
        if brightRatio >= 0.65 && meanBrightness >= 0.94 && darkRatio < 0.18 { return true }
        return false
    }

    var isBlackDominant: Bool {
        if isMostlyWhite { return false }
        if darkRatio >= 0.45 { return true }
        if topDarkRatio >= 0.55 { return true }
        if bottomDarkRatio >= 0.60 && darkRatio >= 0.28 { return true }
        if darkRatio >= 0.32 && darkRatio >= nearWhiteRatio && darkRatio >= brightRatio * 1.1 { return true }
        return false
    }

    var isUniform: Bool {
        if isMostlyWhite || isBlackDominant { return false }
        if meanBrightness < 0.08 { return false }
        if labSpread <= 10 && maxDelta <= 0.22 { return true }
        if labSpread <= 14 && maxDelta <= 0.16 && meanBrightness >= 0.35 { return true }
        return false
    }

    /// 0…1 — how likely the border represents a clean background.
    var borderConfidence: Double {
        if isMostlyWhite { return min(1.0, 0.4 + cornerWhiteRatio * 0.4 + nearWhiteRatio * 0.2) }
        if isBlackDominant { return min(1.0, 0.4 + darkRatio * 0.5) }
        if isUniform { return 0.85 }
        return 0.35
    }

    static func measure(_ raster: Raster, fraction: Double) -> BorderStats {
        let size = raster.size
        let band = max(2, Int(Double(size) * fraction))
        let corner = max(band, Int(Double(size) * 0.14))
        var sum = RGB(0, 0, 0)
        var count = 0.0
        var dark = 0.0, nearWhite = 0.0, bright = 0.0
        var topDark = 0.0, topN = 0.0, bottomDark = 0.0, bottomN = 0.0
        var cornerWhite = 0.0, cornerN = 0.0
        var labs: [LAB] = []
        var rgbs: [RGB] = []

        for y in 0..<size {
            for x in 0..<size {
                let onBorder = x < band || x >= size - band || y < band || y >= size - band
                guard onBorder, let rgb = raster.rgb(x: x, y: y) else { continue }
                sum = sum + rgb
                count += 1
                rgbs.append(rgb)
                labs.append(raster.lab(x: x, y: y, rgb: rgb))
                if rgb.maxChannel <= 30.0 / 255.0 { dark += 1 }
                if rgb.minChannel >= 240.0 / 255.0 { bright += 1 }
                if rgb.minChannel >= 230.0 / 255.0 || rgb.mean >= 235.0 / 255.0 { nearWhite += 1 }
                if y < band {
                    topN += 1
                    if rgb.maxChannel <= 30.0 / 255.0 { topDark += 1 }
                }
                if y >= size - band {
                    bottomN += 1
                    if rgb.maxChannel <= 30.0 / 255.0 { bottomDark += 1 }
                }
                let isCorner =
                    (x < corner && y < corner)
                    || (x >= size - corner && y < corner)
                    || (x < corner && y >= size - corner)
                    || (x >= size - corner && y >= size - corner)
                if isCorner {
                    cornerN += 1
                    if rgb.minChannel >= 230.0 / 255.0 || rgb.mean >= 235.0 / 255.0 {
                        cornerWhite += 1
                    }
                }
            }
        }

        guard count > 0 else {
            return BorderStats(
                mean: RGB(0.5, 0.5, 0.5), meanBrightness: 0.5,
                darkRatio: 0, nearWhiteRatio: 0, brightRatio: 0, cornerWhiteRatio: 0,
                topDarkRatio: 0, bottomDarkRatio: 0, labSpread: 999, maxDelta: 999
            )
        }

        let mean = sum / count
        let meanLab = mean.lab
        var varLab = 0.0
        var maxDelta = 0.0
        for (i, lab) in labs.enumerated() {
            let dL = lab.L - meanLab.L, da = lab.a - meanLab.a, db = lab.b - meanLab.b
            varLab += dL * dL + da * da + db * db
            let d = rgbs[i] - mean
            maxDelta = max(maxDelta, sqrt(d.r * d.r + d.g * d.g + d.b * d.b))
        }

        return BorderStats(
            mean: mean,
            meanBrightness: mean.mean,
            darkRatio: dark / count,
            nearWhiteRatio: nearWhite / count,
            brightRatio: bright / count,
            cornerWhiteRatio: cornerN > 0 ? cornerWhite / cornerN : 0,
            topDarkRatio: topN > 0 ? topDark / topN : 0,
            bottomDarkRatio: bottomN > 0 ? bottomDark / bottomN : 0,
            labSpread: sqrt(varLab / count),
            maxDelta: maxDelta
        )
    }
}

// MARK: - Samples & special fields

/// One raster pixel. `lab` and `hsb` are converted once here and reused by clustering,
/// the pastel/silver fields and the scene flags, instead of being recomputed per pass.
nonisolated struct Sample {
    let lab: LAB
    let rgb: RGB
    let hsb: (h: Double, s: Double, b: Double)
    let edgeWeight: Double
    let isBorder: Bool

    static func collect(from raster: Raster, borderFraction: Double) -> [Sample] {
        let size = raster.size
        let band = max(2, Int(Double(size) * borderFraction))
        let center = Double(size - 1) / 2.0
        let maxDist = hypot(center, center)
        var out: [Sample] = []
        // Nearly every opaque pixel becomes a sample; under-reserving reallocated and
        // copied the whole array while the analyser is on the utility queue.
        out.reserveCapacity(size * size)
        for y in 0..<size {
            for x in 0..<size {
                guard let rgb = raster.rgb(x: x, y: y) else { continue }
                let dx = Double(x) - center, dy = Double(y) - center
                let dist = hypot(dx, dy) / max(maxDist, 1)
                out.append(Sample(
                    lab: raster.lab(x: x, y: y, rgb: rgb),
                    rgb: rgb,
                    hsb: rgb.hsb,
                    edgeWeight: 0.20 + 0.80 * dist,
                    isBorder: x < band || x >= size - band || y < band || y >= size - band
                ))
            }
        }
        return out
    }
}

nonisolated enum SceneFlags {
    /// `multiColor` is passed in so a caller that already classified the scene does not
    /// run the hue histogram twice per artwork.
    static func shouldUseMatteBlack(samples: [Sample], multiColor: Bool) -> Bool {
        // Single bright / saturated colors must NOT collapse to black; only genuinely
        // busy multi-hue scenes anchor to neutral black.
        return multiColor && labSpread(samples) > 28
    }

    static func isMultiColor(samples: [Sample]) -> Bool {
        var hueBuckets = [Int: Int]()
        let n = Double(samples.count)
        for s in samples {
            let hsb = s.hsb
            if hsb.s > 0.18, hsb.b > 0.12, hsb.b < 0.92 {
                hueBuckets[Int((hsb.h * 12).rounded(.down)) % 12, default: 0] += 1
            }
        }
        let distinct = hueBuckets.values.filter { Double($0) / n > 0.04 }.count
        return distinct >= 4
    }

    private static func labSpread(_ samples: [Sample]) -> Double {
        var sumL = 0.0, sumA = 0.0, sumB = 0.0
        let n = Double(samples.count)
        for s in samples {
            sumL += s.lab.L; sumA += s.lab.a; sumB += s.lab.b
        }
        let mean = LAB(L: sumL / n, a: sumA / n, b: sumB / n)
        var varLab = 0.0
        for s in samples {
            let dL = s.lab.L - mean.L, da = s.lab.a - mean.a, db = s.lab.b - mean.b
            varLab += dL * dL + da * da + db * db
        }
        return sqrt(varLab / n)
    }
}
