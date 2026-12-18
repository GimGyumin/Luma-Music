// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import SwiftUI
import Testing
@testable import Luma

/// A line must not turn dark and then light again when it becomes current.
@Suite("Lyric activation continuity")
@MainActor
struct LyricActivationContinuityTests {
    private let words = [LyricDisplayWord(text: "memories", startMs: 1_000, endMs: 2_000, role: .main)]

    private func ink(at ms: Int, dimsUnsung: Bool) throws -> Int {
        let view = LyricWordKaraokeLine(words: words, adjustedMs: ms, fontSize: 48, reduceMotion: true,
                                        dimsUnsung: dimsUnsung)
            .padding(12).background(.black)
        let image = try #require(ImageRenderer(content: view).cgImage)
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        return try pixels.withUnsafeMutableBytes { storage in
            let context = try #require(CGContext(data: storage.baseAddress, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return stride(from: 0, to: storage.count, by: 4).reduce(0) { $0 + Int(storage[$1]) }
        }
    }

    /// An upcoming line whose word clock starts early looks exactly like it did
    /// while idle (every word at full ink, dimmed only by the row).
    @Test func upcomingLineKeepsFullInkWhenItsClockStarts() throws {
        let idle = try ink(at: 10_000, dimsUnsung: false)
        let beforeFirstWord = try ink(at: 900, dimsUnsung: false)
        // The idle state draws the glyphs twice (unsung and sung), which thickens
        // their antialiased edges by a few percent.
        #expect(abs(idle - beforeFirstWord) * 10 < idle)
        // Once current, unsung words dim so the fill is visible.
        let current = try ink(at: 900, dimsUnsung: true)
        #expect(current * 2 < idle)
        #expect(current > 0)
    }

    @Test func cueLineAwaitingItsFirstCueDoesNotFlashFullyLit() {
        func color(awaiting: Bool) -> Color? {
            LyricKaraokeText.attributed("memories", activeThroughByteEnd: nil, isCurrent: true,
                followsPlayback: true, fontSize: 30, awaitsFirstCue: awaiting).foregroundColor
        }
        #expect(color(awaiting: true) == Color.white.opacity(0.40))
        #expect(color(awaiting: false) == Color.white)
    }
}
