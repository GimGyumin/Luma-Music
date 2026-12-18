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

nonisolated struct ArtworkPalette: Equatable, Sendable {
    let background: Color
    let text1: Color
    let text2: Color
    let text3: Color
    let text4: Color
    /// Packed 0xRRGGBB of `background` for persistence / widgets.
    let packedBackground: Int
    var edgeAnalysis: ArtworkEdgeAnalysis? = nil
    var isProvisional: Bool? = nil
}

/// Outcome of analyzing one artwork: the legacy palette plus a rich, appearance-
/// independent `RawArtworkColorAnalysis`.
nonisolated struct ArtworkColorAnalysisResult: Equatable, Sendable {
    let palette: ArtworkPalette
    let raw: RawArtworkColorAnalysis
}

/// Apple Music–style artwork → raw color identity extractor.
///
/// Design note: Apple publishes `backgroundColor` / semantic text colors through artwork
/// metadata. For locally-analyzed artwork we reproduce a similar *visual* result using our
/// own perceptual heuristics. The numeric parameters below (border fraction, cluster count,
/// iterations, skin penalty, etc.) are project-tuned values, **not** Apple-endorsed
/// constants.
///
/// Pipeline (appearance-independent):
/// 1. 128×128 raster downsample (alpha < 0.08 dropped).
/// 2. Border decision tree: white / black / uniform (incl. pastel) / otherwise whole-image.
/// 3. Whole-image perceptual clustering (LAB) with skin *penalty* (not exclusion), scored by
///    colored area so the page follows the artwork's largest *colored* field (the wall), not
///    its largest region (a black suit in front of it).
/// 4. A pastel field only seeds the page when its light pixels agree on a hue.
/// 5. The seed turns, by a bounded amount, toward the artwork's overall warm tone.
/// 6. Busy-scene detection → neutral anchoring.
/// 7. WCAG text contrast.
nonisolated enum AlbumColorAnalyzer {
    private static let analysisSize = 128
    private static let borderFraction = 0.09
    private static let clusterCount = 7
    private static let kMeansIterations = 10

    // MARK: - Public API

    /// Analyze the sides of a portrait, where the photographic backdrop is usually visible.
    /// A garment at the bottom center should not become the color of the entire page.
    static func artistPortrait(from image: PlatformImage) -> ArtistPortraitTreatment? {
        guard let cg = cgImage(from: image), let raster = Raster.make(from: cg, size: 56) else { return nil }
        var samples: [Sample] = []
        var topSum = RGB.black
        var topCount = 0
        for y in 0..<raster.size {
            for x in 0..<raster.size {
                guard let rgb = raster.rgb(x: x, y: y) else { continue }
                let side = min(x, raster.size - 1 - x)
                guard side < 10 || y < 5 else { continue }
                if y < 12 && side < 12 {
                    topSum = topSum + rgb
                    topCount += 1
                }
                let weight = (side < 7 ? 2.0 : 1.0) * (y < raster.size * 2 / 3 ? 1.0 : 0.45)
                samples.append(Sample(lab: raster.lab(x: x, y: y, rgb: rgb),
                    rgb: rgb, hsb: rgb.hsb, edgeWeight: weight, isBorder: true))
            }
        }
        let clusters = KMeans.run(samples: samples, k: min(6, samples.count), iterations: 6)
        // Give neighboring shades of the same backdrop a vote together.
        func support(_ candidate: Cluster) -> Double {
            clusters.reduce(0.0) { score, other in
                score + Double(other.count) * other.edgeWeight
                    * exp(-LAB.distance2(candidate.lab, other.lab) / 200)
            } * (Skin.isSkinTone(candidate.rgb) ? 0.7 : 1.0)
        }
        guard let winner = clusters.max(by: { support($0) < support($1) }) else { return nil }
        var hsb = winner.rgb.hsb
        let lightness = winner.rgb.oklab.L
        let midtone = max(0, 1 - abs(lightness - 0.54) / 0.31)
        hsb.b *= 1 - 0.25 * midtone
        hsb.s = min(0.80, hsb.s)
        let top = topCount > 0 ? topSum / Double(topCount) : winner.rgb
        return ArtistPortraitTreatment(color: RGB(hsb: hsb).color, navigationColor: top.color,
                                      blurred: ArtistPortraitTreatment.blur(cg))
    }

    static func generateArtworkPalette(from image: CGImage) -> ArtworkPalette {
        guard let resolution = resolve(image: image) else {
            return makePalette(rgb: RGB(0.17, 0.17, 0.18))
        }
        return resolution.palette
    }

    static func analyze(from image: PlatformImage, bottomStrip: Bool = false) -> ArtworkColorAnalysisResult? {
        guard let cg = cgImage(from: image) else { return nil }
        if bottomStrip {
            let h = cg.height
            let stripH = max(1, Int(Double(h) * 0.20))
            let y = max(0, h - stripH)
            if let cropped = cg.cropping(to: CGRect(x: 0, y: y, width: cg.width, height: stripH)) {
                return resolve(image: cropped)
            }
        }
        return resolve(image: cg)
    }

    static func packedBackground(from image: PlatformImage, bottomStrip: Bool = false) -> Int? {
        generateArtworkPalette(from: image, bottomStrip: bottomStrip)?.packedBackground
    }

    /// Explicit preparation combines layout facts with the existing color algorithm.
    /// Power budgets pace preparation; they must not change an album's background color.
    static func presentationPalette(from image: PlatformImage) -> ArtworkPalette? {
        guard let cg = cgImage(from: image) else { return nil }
        return presentationPalette(from: cg)
    }

    static func presentationPalette(from image: CGImage) -> ArtworkPalette? {
        guard let edges = ArtworkEdgeAnalyzer.analyze(image) else { return nil }
        var palette = generateArtworkPalette(from: image)
        palette.edgeAnalysis = edges
        palette.isProvisional = false
        return palette
    }

    static func generateArtworkPalette(from image: PlatformImage, bottomStrip: Bool = false) -> ArtworkPalette? {
        guard let cg = cgImage(from: image) else { return nil }
        if bottomStrip {
            let h = cg.height
            let stripH = max(1, Int(Double(h) * 0.20))
            let y = max(0, h - stripH)
            if let cropped = cg.cropping(to: CGRect(x: 0, y: y, width: cg.width, height: stripH)) {
                return generateArtworkPalette(from: cropped)
            }
        }
        return generateArtworkPalette(from: cg)
    }

    static func generateArtworkPalette(from image: PlatformImage) -> ArtworkPalette? {
        generateArtworkPalette(from: image, bottomStrip: false)
    }

    // MARK: - Resolution

    private static func resolve(image: CGImage) -> ArtworkColorAnalysisResult? {
        resolveColors(image: image)
    }

    private static func resolveColors(image: CGImage) -> ArtworkColorAnalysisResult? {
        guard let raster = Raster.make(from: image, size: analysisSize) else { return nil }

        let border = BorderStats.measure(raster, fraction: borderFraction)

        // Step 1: border decision tree.
        if border.isMostlyWhite {
            return pack(raw: RGB.lightThemeWhite, secondary: border.mean, neutral: RGB.lightThemeWhite, borderConfidence: border.cornerWhiteRatio, skin: 0, isMultiColor: false, borderIsLight: true)
        }
        if border.isBlackDominant {
            return pack(raw: .black, secondary: border.mean, neutral: .black, borderConfidence: border.darkRatio, skin: 0, isMultiColor: false)
        }
        if border.isUniform {
            return pack(raw: softPageColor(from: border.mean, preservePastel: true), secondary: border.mean, neutral: border.mean, borderConfidence: 0.9, skin: 0, isMultiColor: false)
        }

        let samples = Sample.collect(from: raster, borderFraction: borderFraction)
        guard !samples.isEmpty else {
            return pack(raw: softPageColor(from: border.mean, preservePastel: true), secondary: border.mean, neutral: border.mean, borderConfidence: border.meanBrightness, skin: 0, isMultiColor: false)
        }

        if let pastel = PastelField.detect(samples) {
            return pack(raw: softPageColor(from: pastel, preservePastel: true), secondary: pastel, neutral: pastel, borderConfidence: 0.75, skin: 0, isMultiColor: false, hinted: .pastel)
        }

        if let silver = MidSilver.detect(samples) {
            return pack(raw: silver, secondary: silver, neutral: silver, borderConfidence: 0.75, skin: 0, isMultiColor: false, hinted: .silver)
        }

        let clusters = KMeans.run(samples: samples, k: min(clusterCount, samples.count), iterations: kMeansIterations)
        guard let winner = ClusterPicker.best(clusters: clusters, total: samples.count) else {
            return pack(raw: softPageColor(from: border.mean, preservePastel: false), secondary: border.mean, neutral: border.mean, borderConfidence: 0.4, skin: 0, isMultiColor: false)
        }

        let skinInfluence = Skin.isSkinTone(winner.rgb) ? ArtworkColorMath.skinInfluence(hsb: winner.rgb.hsb) : 0
        // A face is not a background. When skin wins but the rest of the sleeve
        // is neutral (the white/black *Bad* sleeve), Music keeps a warm grey
        // page; seeding from the skin made the whole player brown. A coloured
        // wall behind a subject still wins, so portrait covers keep their hue.
        var pageSeed = winner.rgb
        if skinInfluence > 0.35 {
            let chromaticBackdrop = clusters.contains { cluster in
                !Skin.isSkinTone(cluster.rgb)
                    && cluster.count >= max(1, samples.count / 20)
                    && hypot(cluster.lab.a, cluster.lab.b) / 128.0 > 0.05
            }
            if !chromaticBackdrop { pageSeed = neutralized(winner.rgb) }
        }
        let page = HueHarmony.refine(softPageColor(from: pageSeed, preservePastel: false), samples: samples)

        // One hue histogram feeds both the neutral-anchor decision and the result flags.
        let isMultiColor = SceneFlags.isMultiColor(samples: samples)

        // Busy / multi-hue scenes → neutral anchoring.
        if SceneFlags.shouldUseMatteBlack(samples: samples, multiColor: isMultiColor) {
            return pack(raw: .black, secondary: winner.rgb, neutral: .black, borderConfidence: border.darkRatio, skin: skinInfluence, isMultiColor: true)
        }

        return pack(raw: page, secondary: winner.rgb, neutral: neutralized(page), borderConfidence: border.borderConfidence, skin: skinInfluence, isMultiColor: isMultiColor)
    }

    private static func pack(
        raw: RGB,
        secondary: RGB,
        neutral: RGB,
        borderConfidence: Double,
        skin: Double,
        isMultiColor: Bool,
        hinted: ArtworkColorClass? = nil,
        borderIsLight: Bool = false
    ) -> ArtworkColorAnalysisResult {
        let palette = makePalette(rgb: raw)
        let hsb = raw.hsb
        let l = raw.relativeLuminance
        let okl = raw.oklab
        let chroma = hypot(okl.a, okl.b)
        let cls = hinted ?? ArtworkColorAnalysisClassifier.classify(hsb: hsb, luminance: l, chroma: chroma, skin: skin)

        let rawAnalysis = RawArtworkColorAnalysis(
            primaryColor: raw.color,
            secondaryColor: secondary.color,
            neutralColor: neutral.color,
            backgroundCandidate: raw.color,
            confidence: cls == .multiColor || cls == .photographic ? 0.55 : 1.0,
            luminance: l,
            chroma: chroma,
            saturation: hsb.s,
            isMostlyBlack: hsb.b < 0.06 || (l < 0.04 && hsb.s < 0.20),
            isMostlyWhite: hsb.s < 0.12 && l >= 0.90,
            isNeutral: hsb.s < 0.14,
            isPastel: cls == .pastel,
            isMetallic: cls == .silver,
            isMultiColor: isMultiColor,
            borderConfidence: borderConfidence,
            skinToneInfluence: skin,
            borderIsLight: borderIsLight,
            colorClass: cls,
            packedBackground: raw.packed
        )
        return ArtworkColorAnalysisResult(palette: palette, raw: rawAnalysis)
    }

    private static func neutralized(_ rgb: RGB) -> RGB {
        var hsb = rgb.hsb
        hsb.s = 0.02
        hsb.b = min(max(hsb.b, 0.12), 0.88)
        return RGB(hsb: hsb)
    }

    // MARK: - Page color shaping

    private static func softPageColor(from raw: RGB, preservePastel: Bool) -> RGB {
        var hsb = raw.hsb
        if hsb.b < 0.08 { return .black }

        if preservePastel || (hsb.s < 0.28 && hsb.b >= 0.45) {
            hsb.s = min(max(hsb.s, 0.02), 0.45)
            hsb.b = min(max(hsb.b, 0.42), 0.92)
            return RGB(hsb: hsb)
        }
        if hsb.s < 0.08, hsb.b >= 0.55, hsb.b <= 0.90 {
            hsb.h = 0.58
            hsb.s = 0.03
            hsb.b = min(max(hsb.b * 0.92, 0.72), 0.80)
            return RGB(hsb: hsb)
        }
        hsb.s = min(hsb.s, 0.78)
        hsb.b = min(max(hsb.b, 0.12), 0.88)
        return RGB(hsb: hsb)
    }

    private static func makePalette(rgb: RGB) -> ArtworkPalette {
        let light = rgb.relativeLuminance > 0.55
        let texts = TextStops.colors(isLight: light)
        return ArtworkPalette(
            background: rgb.color,
            text1: texts.0,
            text2: texts.1,
            text3: texts.2,
            text4: texts.3,
            packedBackground: rgb.packed
        )
    }

    private static func cgImage(from image: PlatformImage) -> CGImage? {
        return image.cgImage
    }
}
