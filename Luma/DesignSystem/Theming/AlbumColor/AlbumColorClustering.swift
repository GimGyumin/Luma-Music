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

// MARK: - K-means (LAB) + skin down-weight

nonisolated struct Cluster {
    var lab: LAB
    var rgb: RGB
    var count: Int
    var edgeWeight: Double
}

nonisolated enum KMeans {
    static func run(samples: [Sample], k: Int, iterations: Int) -> [Cluster] {
        guard k > 0, !samples.isEmpty else { return [] }
        let step = max(1, samples.count / k)
        var centroids = (0..<k).map { samples[min($0 * step, samples.count - 1)].lab }
        var assign = [Int](repeating: 0, count: samples.count)
        let zero = LAB(L: 0, a: 0, b: 0)
        var sums = Array(repeating: zero, count: k)
        var counts = Array(repeating: 0, count: k)

        for _ in 0..<iterations {
            for cluster in 0..<k {
                sums[cluster] = zero
                counts[cluster] = 0
            }
            for (i, s) in samples.enumerated() {
                var best = 0, bestD = Double.greatestFiniteMagnitude
                for (ci, c) in centroids.enumerated() {
                    let d = LAB.distance2(s.lab, c)
                    if d < bestD { bestD = d; best = ci }
                }
                assign[i] = best
                sums[best].L += s.lab.L
                sums[best].a += s.lab.a
                sums[best].b += s.lab.b
                counts[best] += 1
            }
            var moved = false
            for ci in 0..<k where counts[ci] > 0 {
                let n = Double(counts[ci])
                let next = LAB(L: sums[ci].L / n, a: sums[ci].a / n, b: sums[ci].b / n)
                let previous = centroids[ci]
                if next.L != previous.L || next.a != previous.a || next.b != previous.b { moved = true }
                centroids[ci] = next
            }
            // Identical centroids would assign each sample to the same cluster on the next pass.
            if !moved { break }
        }

        var rgbSums = Array(repeating: RGB(0, 0, 0), count: k)
        var wSums = Array(repeating: 0.0, count: k)
        for cluster in 0..<k { counts[cluster] = 0 }
        for (i, s) in samples.enumerated() {
            let c = assign[i]
            rgbSums[c] = rgbSums[c] + s.rgb
            wSums[c] += s.edgeWeight
            counts[c] += 1
        }
        return (0..<k).compactMap { ci in
            guard counts[ci] > 0 else { return nil }
            let n = Double(counts[ci])
            return Cluster(
                lab: centroids[ci],
                rgb: rgbSums[ci] / n,
                count: counts[ci],
                edgeWeight: wSums[ci] / n
            )
        }
    }
}

nonisolated enum ClusterPicker {
    /// The page color follows the artwork's largest *colored* field, not its largest region:
    /// Apple Music keeps the wall behind the subject, never the black suit in front of it.
    /// Area therefore counts weighted by chroma, the border counts a little, and a skin tone
    /// is dampened instead of excluded — a terracotta wall shares a face's hue, and shutting
    /// warm tones out entirely left photographic covers with a gray page.
    private static let minimumShare = 0.03
    private static let maximumChroma = 0.5
    private static let edgeInfluence = 0.15
    private static let skinPenalty = 0.85

    static func best(clusters: [Cluster], total: Int) -> Cluster? {
        let t = max(1, total)
        let scored = clusters.compactMap { c -> (Cluster, Double)? in
            let size = Double(c.count) / Double(t)
            if size < minimumShare { return nil }
            if c.lab.L < 6 || c.lab.L > 96 { return nil }
            let chroma = hypot(c.lab.a, c.lab.b) / 128.0
            // Colored area: a saturated field covering 17% outranks a neutral one at 30%.
            let coloredArea = size.squareRoot() * min(chroma, maximumChroma)
            // The border is the part of the artwork the page continues into.
            let edge = 1 - edgeInfluence + edgeInfluence * min(max(c.edgeWeight, 0), 1)
            let penalty = Skin.isSkinTone(c.rgb) ? skinPenalty : 1.0
            return (c, coloredArea * edge * penalty)
        }
        .sorted { $0.1 > $1.1 }
        return scored.first?.0 ?? clusters.max(by: { $0.count < $1.count })
    }
}

/// The page follows the artwork's overall warm tone, not only its largest single cluster.
///
/// On *Off the Wall* the winning cluster is the brick wall at 18° (bricks, mortar and JPEG
/// haze averaged together), while the artwork's chromatic pixels as a whole sit at 31° —
/// wall, its lit and shadowed parts, the floor — and Apple Music's page is a 30° brown.
/// A single k-means cell under-reads warmth because cool and neutral neighbours pull the
/// cell apart; the artwork's chromatic mass does not. The turn toward that mass is bounded
/// and only applied when the chromatic pixels agree on a hue, so single-hue sleeves,
/// pastel sleeves and multi-colour artwork keep the field they had.
nonisolated enum HueHarmony {
    /// Never turn the field more than this far toward the artwork's mean hue.
    private static let maximumShift = 14.0 / 360
    /// Circular resultant below this means the artwork has no single warm tone to follow.
    private static let minimumCoherence = 0.72
    /// Achromatic seeds have no hue to turn.
    private static let minimumSeedSaturation = 0.15
    /// A field that disagrees with the mean by more than this is a different color family
    /// (a pink logo on a warm photograph), not a shade of it.
    private static let maximumArtworkShift = 45.0 / 360

    static func refine(_ seed: RGB, samples: [Sample]) -> RGB {
        var hsb = seed.hsb
        guard hsb.s >= minimumSeedSaturation, !samples.isEmpty else { return seed }
        var x = 0.0, y = 0.0, weight = 0.0
        for sample in samples {
            let pixel = sample.rgb.hsb
            guard pixel.s >= 0.15, pixel.b >= 0.10, pixel.b <= 0.95 else { continue }
            // Saturation squared: gray mortar and haze carry almost no hue.
            let share = pixel.s * pixel.s
            let angle = 2 * Double.pi * pixel.h
            x += cos(angle) * share
            y += sin(angle) * share
            weight += share
        }
        guard weight > 0, hypot(x, y) / weight >= minimumCoherence else { return seed }
        let mean = atan2(y, x) / (2 * Double.pi)
        var delta = mean - hsb.h
        delta -= (delta + 0.5).rounded(.down)
        guard abs(delta) <= maximumArtworkShift else { return seed }
        let shift = min(max(delta, -maximumShift), maximumShift)
        hsb.h = (hsb.h + shift + 1).truncatingRemainder(dividingBy: 1)
        return RGB(hsb: hsb)
    }
}
