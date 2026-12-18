// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import CoreGraphics
import Foundation
import ImageIO
import Testing
import UIKit
@testable import Luma

@Suite("Artwork local RAM fast path")
@MainActor
struct ArtworkLocalFastPathTests {
    private func png() throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.3, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        let image = try #require(context.makeImage())
        let bytes = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(
            bytes, "public.png" as CFString, 1, nil
        ))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return bytes as Data
    }

    @Test func repeatedLoadOfALocalCoverDoesNotResolveTheDiskAgain() async throws {
        let container = try AppContainer(inMemory: true, engine: FakePlaybackEngine())
        let sid = UUID()
        container.serverState.activeServer = ServerSnapshot(from: ServerConfig(
            id: sid, displayName: "Artwork", baseURL: "https://artwork.example.invalid", username: "test"
        ))
        let id = "local-fast-path-\(UUID())"
        await container.downloadService.persistCover(
            try png(), forId: OriginalArtwork.storageID(id), serverId: sid
        )

        let first = try #require(await container.artworkImageCache.load(
            coverArtId: id, tier: .thumb, allowNetwork: false
        ))
        let resolutionsAfterFirst = container.artworkImageCache.diskCoverResolutionCount
        #expect(resolutionsAfterFirst > 0)

        let second = try #require(await container.artworkImageCache.load(
            coverArtId: id, tier: .thumb, allowNetwork: false
        ))
        #expect(first === second)
        #expect(container.artworkImageCache.diskCoverResolutionCount == resolutionsAfterFirst,
                "A cached local decode must not re-resolve the original path")
    }
}
