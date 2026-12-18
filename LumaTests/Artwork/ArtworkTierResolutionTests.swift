// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
@testable import Luma

@Suite("Artwork tier resolution")
struct ArtworkTierResolutionTests {
    @Test("Small rows keep the 240 px thumbnail", arguments: [nil, 0, 88, 120, 240])
    func smallSizesUseThumb(size: Int?) {
        #expect(ArtworkTier.resolve(requestedPixels: size) == .thumb)
    }

    @Test("Shelf and grid tiles use the 480 px tier", arguments: [241, 280, 320, 360, 400, 479])
    func midSizesUseGrid(size: Int) {
        #expect(ArtworkTier.resolve(requestedPixels: size) == .grid)
    }

    @Test("Large surfaces keep the 1200 px hero", arguments: [480, 500, 600, 1200])
    func largeSizesUseHero(size: Int) {
        #expect(ArtworkTier.resolve(requestedPixels: size) == .hero)
    }

    @Test("Each tier decodes at a distinct, increasing size")
    func decodeSizesIncrease() {
        let pixels = ArtworkTier.allCases.map(\.decodePixels)
        #expect(pixels == [240, 480, 1200])
    }

    @Test("A grid file over 1 MB is treated as a mislabeled master")
    func gridOversizeThreshold() {
        #expect(!ArtworkImageCache.diskFileLooksOversized(byteCount: 400_000, tier: .grid))
        #expect(ArtworkImageCache.diskFileLooksOversized(byteCount: 1_200_000, tier: .grid))
    }
}

@Suite("Server artwork bytes kept as received")
struct ArtworkServerBytesPolicyTests {
    @Test("A server-resized JPEG within the tier is stored without re-encoding")
    func resizedJPEGIsKept() {
        #expect(ArtworkImageCache.shouldPersistServerBytes(isJPEG: true, sourceMaxPixels: 240, byteCount: 30_000, tier: .thumb))
        #expect(ArtworkImageCache.shouldPersistServerBytes(isJPEG: true, sourceMaxPixels: 480, byteCount: 90_000, tier: .grid))
    }

    @Test("Masters, PNGs, unknown sizes and oversized files are re-encoded")
    func otherResponsesAreReencoded() {
        #expect(!ArtworkImageCache.shouldPersistServerBytes(isJPEG: true, sourceMaxPixels: 3000, byteCount: 900_000, tier: .thumb))
        #expect(!ArtworkImageCache.shouldPersistServerBytes(isJPEG: false, sourceMaxPixels: 240, byteCount: 30_000, tier: .thumb))
        #expect(!ArtworkImageCache.shouldPersistServerBytes(isJPEG: true, sourceMaxPixels: nil, byteCount: 30_000, tier: .thumb))
        #expect(!ArtworkImageCache.shouldPersistServerBytes(isJPEG: true, sourceMaxPixels: 240, byteCount: 400_000, tier: .thumb))
    }
}
