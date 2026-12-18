// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import Luma

/// Pins the analyser's observable outcomes. The analyser caches each sample's LAB/HSB
/// conversion and classifies the scene once per artwork; these tests fail if that
/// refactor (or a later one) changes a palette or a classification.
struct ArtworkColorAnchorTests {
    private static func image(
        width: Int = 96,
        height: Int = 96,
        draw: (CGContext) -> Void
    ) -> UIImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        draw(context)
        return UIImage(cgImage: context.makeImage()!)
    }

    private static func solid(_ color: (CGFloat, CGFloat, CGFloat), size: Int = 96) -> UIImage {
        image(width: size, height: size) { context in
            context.setFillColor(red: color.0, green: color.1, blue: color.2, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        }
    }

    @Test func analysisIsDeterministicForTheSameArtwork() {
        let artwork = Self.solid((0.40, 0.20, 0.60))
        let first = AlbumColorAnalyzer.generateArtworkPalette(from: artwork)
        let second = AlbumColorAnalyzer.generateArtworkPalette(from: artwork)
        #expect(first == second)
        #expect(first?.packedBackground == second?.packedBackground)
    }

    @Test func blackArtworkAnchorsToMatteBlack() {
        let palette = AlbumColorAnalyzer.generateArtworkPalette(from: Self.solid((0, 0, 0)))
        #expect(palette?.packedBackground == 0x000000)
    }

    @Test func whiteArtworkAnchorsToLightThemeWhite() {
        let palette = AlbumColorAnalyzer.generateArtworkPalette(from: Self.solid((1, 1, 1)))
        // RGB.lightThemeWhite == (0.97, 0.97, 0.975)
        #expect(palette?.packedBackground == 0xF7F7F8)
    }

    @Test func uniformSaturatedArtworkKeepsItsHue() {
        let palette = AlbumColorAnalyzer.generateArtworkPalette(from: Self.solid((0, 0, 1)))
        let packed = palette?.packedBackground
        #expect(packed != nil)
        guard let packed else { return }
        let red = (packed >> 16) & 0xFF
        let green = (packed >> 8) & 0xFF
        let blue = packed & 0xFF
        // Page-color shaping clamps saturation/brightness but must not rotate the hue.
        #expect(blue > red)
        #expect(green == red)
        #expect(blue >= 0x80)
    }

    @Test func multiHueArtworkIsFlaggedAsMultiColor() {
        let hues: [(CGFloat, CGFloat, CGFloat)] = [
            (0.90, 0.10, 0.10), (0.10, 0.80, 0.15), (0.15, 0.25, 0.90),
            (0.85, 0.75, 0.10), (0.65, 0.15, 0.80), (0.10, 0.75, 0.80)
        ]
        let artwork = Self.image() { context in
            let stripe = CGFloat(16)
            for (index, hue) in hues.enumerated() {
                context.setFillColor(red: hue.0, green: hue.1, blue: hue.2, alpha: 1)
                context.fill(CGRect(x: stripe * CGFloat(index), y: 0, width: stripe, height: 96))
            }
        }
        let analysis = AlbumColorAnalyzer.analyze(from: artwork)
        #expect(analysis?.raw.isMultiColor == true)
    }

    /// Replacing a cover must not leave any of the three derived stores holding the old
    /// artwork: whole-image dominant, bottom-strip artist tone, raw analysis and palette.
    @Test @MainActor func invalidatingACoverDropsEveryDerivedColor() {
        let id = "invalidate-\(UUID().uuidString)"
        let artwork = Self.solid((0.20, 0.40, 0.80))
        let extractor = DominantColorExtractor()
        // `invalidate` schedules the coalesced persistence write itself.
        defer { extractor.invalidate(for: id) }

        if let palette = AlbumColorAnalyzer.generateArtworkPalette(from: artwork) {
            ColorCache.store(palette, for: id)
        }
        _ = extractor.storeBottomStripColor(packed: 0x112233, for: id)
        #expect(extractor.rawAnalysis(for: id, image: artwork) != nil)

        extractor.invalidate(for: id)

        #expect(ColorCache.palette(for: id) == nil)
        #expect(extractor.cachedRawAnalysis(for: id) == nil)
        let refreshed = extractor.storeBottomStripColor(packed: 0x445566, for: id)
        #expect(refreshed == DominantColorExtractor.unpack(0x445566))
    }
}
