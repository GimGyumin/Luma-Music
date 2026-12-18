// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import CoreGraphics
import ImageIO
import SwiftUI
import Testing
@testable import Luma

@Suite("Standard player screenshot reference")
@MainActor
struct StandardPlayerArtworkReferenceTests {
    @Test(arguments: [true, false])
    func artworkMatchesSuppliedScreenshot(playing: Bool) throws {
        // Render the reference proportions in a 402pt phone viewport.
        let pixelScale: CGFloat = 588.0 / 402.0
        let viewport = CGSize(width: 402, height: 1280 / pixelScale)
        let renderer = ImageRenderer(content:
            ImmersivePlayerControlsLayout(topInset: 62, bottomInset: 34, showsStandardArtwork: true) {
                Color.green
                Color.blue
                Color.blue
                Color.blue
                Color.blue
                StandardPlayerArtworkSlot(isPlaying: playing, reduceMotion: false) { _ in
                    Color(.sRGB, red: 1, green: 0, blue: 0)
                }
            }
            .frame(width: viewport.width, height: viewport.height)
            .background(.black)
        )
        renderer.scale = pixelScale
        let image = try #require(renderer.cgImage)
        let rect = try artworkBounds(image)
        let reference = playing ? CGRect(x: 47, y: 140, width: 494, height: 494)
            : CGRect(x: 114, y: 207, width: 361, height: 361)
        #expect(abs(rect.minX - reference.minX) <= 2)
        #expect(abs(rect.minY - reference.minY) <= 2)
        #expect(abs(rect.width - reference.width) <= 2)
        #expect(abs(rect.height - reference.height) <= 2)
        let corner = CGPoint(x: rect.minX + 2, y: rect.minY + 2)
        #expect(!containsArtworkPixel(image, at: corner))
        #expect(containsArtworkPixel(image, at: CGPoint(x: rect.midX, y: rect.minY + 2)))
        // Native renderer diagnostic, not a manipulated user screenshot.
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("luma-standard-reference-\(playing ? "playing" : "paused").png")
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        print("Artwork reference render: \(url.path)")
    }

    @Test func artworkClearsTitleAndHandleOnSmallAndLargePhones() {
        for size in [CGSize(width: 320, height: 568), CGSize(width: 375, height: 667),
                     CGSize(width: 393, height: 852), CGSize(width: 402, height: 874),
                     CGSize(width: 430, height: 932)] {
            let metrics = ImmersivePlayerMetrics(size: size, topInset: size.height > 800 ? 62 : 20,
                                                bottomInset: size.height > 800 ? 34 : 0)
            let art = metrics.standardArtworkFrame
            #expect(art.width == art.height && art.width > 0)
            #expect(art.minY >= metrics.topInset + ImmersivePlayerMetrics.panelTopGap)
            #expect(art.maxY <= metrics.infoTop - LumaSpacing.xl + 0.01)
            #expect(art.minX >= 32 && art.maxX <= size.width - 32)
        }
    }

    private func containsArtworkPixel(_ image: CGImage, at point: CGPoint) -> Bool {
        guard let pixel = image.cropping(to: CGRect(origin: point, size: CGSize(width: 1, height: 1))) else {
            return false
        }
        var rgba = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(data: &rgba, width: 1, height: 1,
            bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return rgba[0] > 230 && rgba[1] < 20 && rgba[2] < 20
    }

    private func artworkBounds(_ image: CGImage) throws -> CGRect {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try #require(CGContext(data: &pixels, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var result = CGRect.null
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                if pixels[i] > 230 && pixels[i + 1] < 20 && pixels[i + 2] < 20 {
                    result = result.union(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
        }
        return result
    }
}

