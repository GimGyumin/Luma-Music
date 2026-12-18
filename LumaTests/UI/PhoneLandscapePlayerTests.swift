// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import CoreGraphics
import SwiftUI
import Testing
@testable import Luma

@Suite("Phone landscape player")
@MainActor
struct PhoneLandscapePlayerTests {
    @Test func immersiveArtworkLeavesRoomForTheEdgeColors() {
        let size = CGSize(width: 874, height: 402)
        for insets in [EdgeInsets(), EdgeInsets(top: 0, leading: 59, bottom: 21, trailing: 59)] {
            let metrics = PhoneLandscapePlayerMetrics(size: size, safeAreaInsets: insets)
            let artwork = metrics.immersiveArtworkFrame
            #expect(artwork.minX >= insets.leading)
            #expect(artwork.minX > 0)
            #expect(artwork.minY == 0 && artwork.maxY == size.height)
            #expect(artwork.width > 0)
            #expect(artwork.maxX < metrics.controlsFrame.minX)
            #expect(metrics.artworkFrame.width == metrics.artworkFrame.height)
        }
    }

    @Test func edgeColorsComeFromTheVisibleCropOnEachSide() throws {
        let context = try #require(CGContext(data: nil, width: 120, height: 60,
            bitsPerComponent: 8, bytesPerRow: 120 * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 120, height: 60))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 25, y: 0, width: 35, height: 60))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: 60, y: 0, width: 35, height: 60))

        let image = try #require(context.makeImage())
        let edges = try #require(LandscapeArtworkEdgeColors(image: image, cropAspectRatio: 1))
        #expect(edges.left?.red == 255 && edges.left?.green == 0)
        #expect(edges.right?.blue == 255 && edges.right?.green == 0)
    }

    @Test func immersivePhonePreservesArtworkAspectRatioAndBoundsOverscan() {
        for size in [CGSize(width: 568, height: 320), CGSize(width: 874, height: 402)] {
            for insets in [EdgeInsets(top: 0, leading: 59, bottom: 21, trailing: 0),
                           EdgeInsets(top: 0, leading: 0, bottom: 21, trailing: 59)] {
                let metrics = PhoneLandscapePlayerMetrics(size: size, safeAreaInsets: insets)
                let controls = metrics.immersivePhoneControlsFrame
                for imageSize in [CGSize(width: 630, height: 706), CGSize(width: 900, height: 1200),
                                  CGSize(width: 800, height: 800), CGSize(width: 1200, height: 630)] {
                    let artwork = metrics.immersivePhoneArtworkFrame(imageSize: imageSize)
                    #expect(artwork.minX >= max(insets.leading, size.width * 0.064) - 0.001)
                    #expect(artwork.maxX < controls.minX)
                    #expect(artwork.height <= size.height * 1.10 + 0.001)
                    #expect(abs(artwork.width / artwork.height - imageSize.width / imageSize.height) < 0.001)
                    #expect(artwork.minY >= 0)
                    #expect(abs(artwork.midY - max(size.height, artwork.height) / 2) < 0.001)
                }
                #expect(controls.width >= 180)
                #expect(controls.maxX <= size.width - insets.trailing)
                #expect(controls.maxY == size.height - insets.bottom)
            }
        }
    }

    @Test func referenceViewportUsesOnlyOneTrailingGutter() {
        let viewport = CGSize(width: 768, height: 353)
        let metrics = PhoneLandscapePlayerMetrics(size: viewport,
            safeAreaInsets: EdgeInsets(top: 0, leading: 51, bottom: 11, trailing: 51))
        let panel = metrics.immersivePhoneControlsFrame
        #expect(abs(panel.minX * 2 - 756) < 1)
        #expect(abs(panel.maxX * 2 - 1427) < 1)
        #expect(abs(panel.width * 2 - 671) < 1)

        let largerInsets = PhoneLandscapePlayerMetrics(size: viewport,
            safeAreaInsets: EdgeInsets(top: 0, leading: 59, bottom: 11, trailing: 59))
        #expect(largerInsets.immersivePhoneControlsFrame.minX == panel.minX)
        #expect(largerInsets.immersivePhoneControlsFrame.maxX == viewport.width - 59)

        let artwork = metrics.immersivePhoneArtworkFrame(imageSize: CGSize(width: 900, height: 1200))
        #expect(abs(artwork.minX * 2 - 102) < 1)
        #expect(abs(artwork.height / viewport.height - 1.10) < 0.001)
    }

    @Test func leftExtensionAndRightPanelContainOnlyBackgroundPixels() throws {
        let size = CGSize(width: 768, height: 353)
        let metrics = PhoneLandscapePlayerMetrics(size: size)
        let artwork = metrics.immersivePhoneArtworkFrame(imageSize: CGSize(width: 630, height: 706))
        let renderer = ImageRenderer(content: ZStack(alignment: .topLeading) {
            LandscapePlayerBackdrop(colors: nil, base: Color.blue,
                                    artworkStart: artwork.minX / size.width, artworkEnd: artwork.maxX / size.width,
                                    controlsStart: metrics.immersivePhoneControlsFrame.minX / size.width)
            Color.red.frame(width: artwork.width, height: artwork.height)
                .mask { LandscapeArtworkFade(fitted: true) }
                .position(x: artwork.midX, y: artwork.midY)
        }.frame(width: size.width, height: size.height))
        let render = try #require(renderer.cgImage)
        let srgb = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: render.width, height: render.height,
            bitsPerComponent: 8, bytesPerRow: render.width * 4, space: srgb,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
        context.draw(render, in: CGRect(origin: .zero, size: size))
        let pixel = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        func red(_ x: CGFloat) -> UInt8 {
            pixel[(render.height / 2 * render.width + Int(x)) * 4]
        }
        #expect(red(20) < 12)
        let leadingBlend = red(artwork.minX + artwork.width * 0.02)
        #expect(leadingBlend > 12 && leadingBlend < 210)
        #expect(red(artwork.midX) > 245)
        let trailingBlend = red(artwork.maxX - artwork.width * 0.02)
        #expect(trailingBlend > 12 && trailingBlend < 210)
        #expect(red(artwork.maxX - artwork.width * 0.06) > trailingBlend)
        #expect(red(440) < 12)
    }

    @Test func backdropUsesDifferentTonesAtTheTopAndBottomOfTheControls() throws {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: 64, height: 64,
            bitsPerComponent: 8, bytesPerRow: 256, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 0.16, green: 0.36, blue: 0.84, alpha: 1)
        context.fill(CGRect(x: 0, y: 32, width: 64, height: 32))
        context.setFillColor(red: 0.94, green: 0.58, blue: 0.19, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 32))
        let source = try #require(context.makeImage())
        let colors = try #require(LandscapeArtworkEdgeColors(image: source, cropAspectRatio: 1))
        #expect(colors.upperRight?.blue ?? 0 > colors.upperRight?.red ?? 0)
        #expect(colors.lowerRight?.red ?? 0 > colors.lowerRight?.blue ?? 0)

        let renderer = ImageRenderer(content: LandscapePlayerBackdrop(colors: colors, base: .black, artworkStart: 0.06, artworkEnd: 0.46, controlsStart: 0.49)
            .frame(width: 80, height: 48))
        let backdrop = try #require(renderer.cgImage)
        let sample = try #require(CGContext(data: nil, width: 80, height: 48,
            bitsPerComponent: 8, bytesPerRow: 320, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
        sample.draw(backdrop, in: CGRect(x: 0, y: 0, width: 80, height: 48))
        let pixels = try #require(sample.data).assumingMemoryBound(to: UInt8.self)
        let top = (5 * 80 + 72) * 4
        let bottom = (42 * 80 + 72) * 4
        #expect(pixels[top + 2] > pixels[top])
        #expect(pixels[bottom] > pixels[bottom + 2])
    }

    @Test func nearWhiteSleeveKeepsTheLeadingGutterAsBrightAsTheEdge() throws {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let bitmap = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let sleeve = try #require(CGContext(data: nil, width: 32, height: 32,
            bitsPerComponent: 8, bytesPerRow: 128, space: space, bitmapInfo: bitmap))
        sleeve.setFillColor(gray: 0.96, alpha: 1)
        sleeve.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        let image = try #require(sleeve.makeImage())
        let edges = try #require(LandscapeArtworkEdgeColors(image: image))
        let renderer = ImageRenderer(content: LandscapePlayerBackdrop(colors: edges, base: .white,
            artworkStart: 0.10, artworkEnd: 0.45, controlsStart: 0.50, prefersDarkInk: true)
            .frame(width: 200, height: 80))
        let rendered = try #require(renderer.cgImage)
        let sample = try #require(CGContext(data: nil, width: 200, height: 80,
            bitsPerComponent: 8, bytesPerRow: 800, space: space, bitmapInfo: bitmap))
        sample.draw(rendered, in: CGRect(x: 0, y: 0, width: 200, height: 80))
        let pixels = try #require(sample.data).assumingMemoryBound(to: UInt8.self)
        let gutter = Int(pixels[(40 * 200 + 5) * 4])
        let seam = Int(pixels[(40 * 200 + 20) * 4])
        #expect(abs(gutter - seam) <= 3)
        #expect(seam >= 242)
    }

    @Test func borderHighlightsFollowTheFittedArtworkIntoBothExtensions() throws {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let bitmap = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let source = try #require(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8,
                                            bytesPerRow: 256, space: space, bitmapInfo: bitmap))
        source.setFillColor(gray: 0.08, alpha: 1)
        source.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        source.setFillColor(gray: 0.95, alpha: 1)
        source.fill(CGRect(x: 0, y: 28, width: 64, height: 12))
        let image = try #require(source.makeImage())
        let colors = try #require(LandscapeArtworkEdgeColors(image: image))
        let render = ImageRenderer(content: LandscapePlayerBackdrop(colors: colors, base: .black,
            artworkStart: 0.18, artworkEnd: 0.48, controlsStart: 0.53, artworkTop: 0, artworkHeight: 1.1)
            .frame(width: 256, height: 128))
        let capture = try #require(render.cgImage)
        let output = try #require(CGContext(data: nil, width: 256, height: 128, bitsPerComponent: 8,
                                            bytesPerRow: 1024, space: space, bitmapInfo: bitmap))
        output.draw(capture, in: CGRect(x: 0, y: 0, width: 256, height: 128))
        let pixels = try #require(output.data).assumingMemoryBound(to: UInt8.self)
        func brightness(_ x: Int, _ y: Int) -> Int { Int(pixels[(y * 256 + x) * 4]) }
        let bandY = 66
        for x in [40, 125] {
            #expect(brightness(x, bandY) - brightness(x, 25) > 70)
        }
        #expect(brightness(40, bandY) > brightness(4, bandY) + 50)
        #expect(brightness(125, bandY) > brightness(200, bandY) + 50)
    }

    @Test func neutralEdgesKeepTheirToneAtTheSeamAndPickUpInteriorHueBehindControls() throws {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let source = try #require(CGContext(data: nil, width: 64, height: 64,
            bitsPerComponent: 8, bytesPerRow: 256, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
        source.setFillColor(red: 0.56, green: 0.56, blue: 0.57, alpha: 1)
        source.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        source.setFillColor(red: 0.64, green: 0.43, blue: 0.28, alpha: 1)
        source.fill(CGRect(x: 30, y: 12, width: 22, height: 40))
        let image = try #require(source.makeImage())
        let colors = try #require(LandscapeArtworkEdgeColors(image: image))
        let renderer = ImageRenderer(content: LandscapePlayerBackdrop(colors: colors, base: .white,
            artworkStart: 0.064, artworkEnd: 0.445, controlsStart: 0.492)
            .frame(width: 64, height: 64))
        let render = try #require(renderer.cgImage)
        source.draw(render, in: CGRect(x: 0, y: 0, width: 64, height: 64))
        let pixels = try #require(source.data).assumingMemoryBound(to: UInt8.self)
        let left = (32 * 64 + 2) * 4
        let seam = (32 * 64 + 29) * 4
        let nearControls = (32 * 64 + 33) * 4
        let panel = (32 * 64 + 54) * 4
        #expect(abs(Int(pixels[left]) - Int((0.56 * 255).rounded())) < 4)
        #expect(abs(Int(pixels[left]) - Int(pixels[left + 2])) < 5)
        #expect(pixels[seam] >= 105 && pixels[seam] <= 135)
        #expect(Int(pixels[nearControls]) - Int(pixels[panel]) >= 4)
        #expect(pixels[panel] > pixels[panel + 1] && pixels[panel + 1] > pixels[panel + 2])
        #expect(pixels[panel] < 90)
    }

    @Test func safeAreaInsetsKeepBothColumnsInsideTheUsableViewport() {
        let metrics = PhoneLandscapePlayerMetrics(
            size: CGSize(width: 874, height: 402),
            safeAreaInsets: EdgeInsets(top: 0, leading: 59, bottom: 21, trailing: 59)
        )
        #expect(metrics.artworkFrame.minX >= 59)
        #expect(metrics.artworkFrame.minY >= 0)
        #expect(metrics.artworkFrame.maxY <= 402 - 21)
        #expect(metrics.controlsFrame.minX > metrics.artworkFrame.maxX)
        #expect(metrics.controlsFrame.maxY <= 402 - 21)
        #expect(metrics.controlsFrame.maxX <= 874 - 59)
    }

    @Test func artworkAndControlsStaySeparateAcrossPhoneViewports() throws {
        // Full-screen sizes. The reference margins keep the columns clear of
        // landscape camera cutouts and leave room for 44pt tap targets.
        for size in [CGSize(width: 568, height: 320), CGSize(width: 724, height: 354),
                     CGSize(width: 780, height: 369), CGSize(width: 874, height: 410)] {
            let renderer = ImageRenderer(content:
                PhoneLandscapePlayerColumns {
                    Color(.sRGB, red: 1, green: 0, blue: 0, opacity: 1)
                } controls: { _ in
                    Color(.sRGB, red: 0, green: 0, blue: 1, opacity: 1).frame(minWidth: 180)
                }
                .frame(width: size.width, height: size.height)
            )
            renderer.scale = 1
            let image = try #require(renderer.cgImage)
            let width = image.width, height = image.height
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            let context = try #require(CGContext(data: &pixels, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(origin: .zero, size: size))
            var red = CGRect.null, blue = CGRect.null
            for y in 0..<height {
                for x in 0..<width {
                    let i = (y * width + x) * 4
                    if pixels[i] > 200 && pixels[i + 2] < 20 {
                        red = red.union(CGRect(x: x, y: y, width: 1, height: 1))
                    }
                    if pixels[i + 2] > 200 && pixels[i] < 20 {
                        blue = blue.union(CGRect(x: x, y: y, width: 1, height: 1))
                    }
                }
            }
            #expect(!red.isNull && !blue.isNull)
            #expect(abs(red.width - red.height) <= 1)
            #expect(blue.minX - red.maxX >= 23)
            #expect(red.minX >= 23 && blue.maxX <= size.width - 23)
            #expect(blue.width >= 180)
            #expect(red.minY > 0 && red.maxY < size.height)
        }
    }
}
