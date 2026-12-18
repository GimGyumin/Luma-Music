// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import CoreGraphics
import Foundation
import Testing
@testable import Luma

@Suite("Artwork pixel color math")
struct ArtworkPixelMathTests {
    @Test func opaquePixelKeepsItsChannels() throws {
        let color = try #require(ArtworkPixelMath.straightColor(
            red: 200, green: 100, blue: 50, alpha: 255
        ))
        #expect(abs(color.red - 200.0 / 255) < 1e-9)
        #expect(abs(color.green - 100.0 / 255) < 1e-9)
        #expect(abs(color.blue - 50.0 / 255) < 1e-9)
    }

    @Test func semiTransparentPremultipliedPixelIsUnpremultiplied() throws {
        // 50% alpha with a premultiplied red of 64 represents a straight red of 128/255.
        let color = try #require(ArtworkPixelMath.straightColor(
            red: 64, green: 0, blue: 32, alpha: 128
        ))
        #expect(abs(color.red - 0.5) < 1e-9)
        #expect(abs(color.green - 0) < 1e-9)
        #expect(abs(color.blue - 0.25) < 1e-9)
    }

    @Test func transparentAndNearlyTransparentPixelsAreIgnored() {
        #expect(ArtworkPixelMath.straightColor(red: 255, green: 0, blue: 0, alpha: 0) == nil)
        #expect(ArtworkPixelMath.straightColor(red: 20, green: 20, blue: 20, alpha: 20) == nil)
    }

    @Test func semiTransparentArtworkKeepsTheOpaquePaletteIdentity() throws {
        func image(alpha: CGFloat) -> CGImage? {
            let size = 64
            guard let context = CGContext(
                data: nil, width: size, height: size, bitsPerComponent: 8,
                bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }
            context.setFillColor(CGColor(red: 0.8, green: 0.2, blue: 0.1, alpha: alpha))
            context.fill(CGRect(x: 0, y: 0, width: size, height: size))
            return context.makeImage()
        }
        let opaque = try #require(image(alpha: 1))
        let half = try #require(image(alpha: 0.5))
        let opaquePacked = AlbumColorAnalyzer.generateArtworkPalette(from: opaque).packedBackground
        let halfPacked = AlbumColorAnalyzer.generateArtworkPalette(from: half).packedBackground
        func channels(_ value: Int) -> (Int, Int, Int) {
            ((value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF)
        }
        let a = channels(opaquePacked)
        let b = channels(halfPacked)
        #expect(abs(a.0 - b.0) <= 3)
        #expect(abs(a.1 - b.1) <= 3)
        #expect(abs(a.2 - b.2) <= 3)
    }

    @Test func displayP3NeutralArtworkMatchesTheSRGBPalette() throws {
        func image(space: CGColorSpace) -> CGImage? {
            let size = 64
            guard let context = CGContext(
                data: nil, width: size, height: size, bitsPerComponent: 8,
                bytesPerRow: size * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }
            guard let gray = CGColor(colorSpace: space, components: [0.5, 0.5, 0.5, 1]) else { return nil }
            context.setFillColor(gray)
            context.fill(CGRect(x: 0, y: 0, width: size, height: size))
            return context.makeImage()
        }
        let srgb = try #require(image(space: CGColorSpaceCreateDeviceRGB()))
        let p3Space = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let p3 = try #require(image(space: p3Space))
        let a = AlbumColorAnalyzer.generateArtworkPalette(from: srgb).packedBackground
        let b = AlbumColorAnalyzer.generateArtworkPalette(from: p3).packedBackground
        #expect(a == b)
    }

    @Test func invalidPremultipliedChannelsClampInsteadOfOverflowing() throws {
        let color = try #require(ArtworkPixelMath.straightColor(
            red: 200, green: 128, blue: 255, alpha: 64
        ))
        #expect((0...1).contains(color.red))
        #expect((0...1).contains(color.green))
        #expect((0...1).contains(color.blue))
        #expect(color.red == 1)
    }
}
