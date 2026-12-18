// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import SwiftUI
import Testing
@testable import Luma

@Suite("Player artwork playback motion")
@MainActor
struct PlayerArtworkPlaybackMotionTests {
    @Test func pausedArtworkContractsInsideAnUnchangedSlot() throws {
        func bounds(playing: Bool) throws -> CGRect {
            let renderer = ImageRenderer(content: Color.red.frame(width: 200, height: 200)
                .modifier(PlayerArtworkPlaybackModifier(isPlaying: playing, reduceMotion: false))
                .frame(width: 240, height: 240))
            renderer.scale = 1
            let image = try #require(renderer.cgImage)
            #expect(image.width == 240 && image.height == 240)
            var pixels = [UInt8](repeating: 0, count: 240 * 240 * 4)
            let context = try #require(CGContext(data: &pixels, width: 240, height: 240,
                bitsPerComponent: 8, bytesPerRow: 240 * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: 240, height: 240))
            var result = CGRect.null
            for y in 0..<240 {
                for x in 0..<240 where pixels[(y * 240 + x) * 4] > 200 {
                    result = result.union(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
            return result
        }
        let playing = try bounds(playing: true), paused = try bounds(playing: false)
        #expect(abs(playing.width - 200) <= 1)
        #expect(abs(paused.width - 146) <= 1)
        #expect(abs(playing.midX - paused.midX) <= 1)
        #expect(abs(playing.midY - paused.midY) <= 1)
    }
}
