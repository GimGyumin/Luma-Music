// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import SwiftSonic
import Testing
@testable import Luma

@Suite("Player landscape reference and timing")
@MainActor
struct PlayerLandscapeInteractionTests {
    @Test func landscapeMatchesReferenceAndLyricsReachScreenBottom() throws {
        let size = CGSize(width: 1280, height: 588)
        let metrics = PhoneLandscapePlayerMetrics(size: size)
        #expect(metrics.artworkFrame == CGRect(x: 126, y: 85, width: 420, height: 420))
        #expect(metrics.controlsFrame.minX == 600)
        #expect(metrics.controlsFrame.maxY == 588)
        let renderer = ImageRenderer(content: PhoneLandscapePlayerColumns {
            Color.red
        } controls: { _ in
            Color.blue
        }.frame(width: size.width, height: size.height))
        let image = try #require(renderer.cgImage)
        let context = try #require(CGContext(data: nil, width: image.width, height: image.height,
            bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(origin: .zero, size: size))
        // The control/lyrics column reaches the last raster row; there is no footer-sized clip.
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        let bottomRow = (image.height - 1) * context.bytesPerRow
        let blueOffset = 800 * 4 + 2
        #expect(pixels[bottomRow + blueOffset] > 200)
    }

    @Test func verticalAndDiagonalPansAreRejectedBeforeTrackSkipRecognition() {
        for direction in [CGSize(width: 0, height: 100), CGSize(width: 20, height: 100),
                          CGSize(width: 20, height: -100), CGSize(width: 100, height: 100), .zero] {
            #expect(!PlayerArtworkGesturePolicy.isHorizontal(velocity: direction))
        }
        #expect(PlayerArtworkGesturePolicy.isHorizontal(velocity: .init(width: 100, height: 10)))
        #expect(PlayerArtworkGesturePolicy.isHorizontal(velocity: .init(width: -100, height: 10)))
    }

    @Test(arguments: [
        (translation: -81.0, velocity: 0.0, expected: PlayerArtworkGesturePolicy.Skip?.some(.next)),
        (translation: 81, velocity: 0, expected: .previous),
        (translation: -10, velocity: -201, expected: .next),
        (translation: 10, velocity: 201, expected: .previous),
        // Distance and speed disagree: next wins, whichever of the two asks for it.
        (translation: -90, velocity: 300, expected: .next),
        (translation: 90, velocity: -300, expected: .next),
        (translation: 80, velocity: 200, expected: nil),
        (translation: -80, velocity: -200, expected: nil),
        (translation: 0, velocity: 0, expected: nil)
    ])
    func artworkSwipeNeedsDistanceOrSpeed(
        translation: Double, velocity: Double, expected: PlayerArtworkGesturePolicy.Skip?
    ) {
        #expect(PlayerArtworkGesturePolicy.skip(translation: translation, velocity: velocity) == expected)
    }

    @Test func leadEmphasisWaitsForNextPhraseWithoutChangingVocalTiming() throws {
        let container = try AppContainer(inMemory: true, engine: FakePlaybackEngine())
        let vm = LyricsViewModel(songId: "release", serverId: UUID(), lyricsService: container.lyricsService,
            playerService: container.playerService, playerState: container.playerState)
        let doc = try AppleLyricTTMLParser.parse(string: """
        <tt xmlns="http://www.w3.org/ns/ttml"><body><div>
        <p begin="0" end="1"><span begin="0" end="1">First</span></p>
        <p begin="3" end="4"><span begin="3" end="4">Second</span></p>
        <p begin="12" end="13"><span begin="12" end="13">After gap</span></p>
        </div></body></tt>
        """)
        vm.lyricDocument = doc
        vm.displayRows = LyricDisplayBuilder.rows(from: doc)
        vm.state = .loaded(StructuredLyrics(lang: "en", synced: true,
            line: [Line(value: "First", start: 0), Line(value: "Second", start: 3000)]))
        vm.update(elapsedMs: 2000)
        #expect(vm.activeLineIndices.isEmpty)
        #expect(vm.emphasizedLineIndices == [0])
        vm.update(elapsedMs: 2879)
        #expect(vm.emphasizedLineIndices == [0])
        #expect(vm.currentLineIndex == 0)
        #expect(vm.scrollLineIndex == 0)
        vm.update(elapsedMs: 2880)
        #expect(vm.emphasizedLineIndices == [0])
        #expect(vm.currentLineIndex == 0)
        #expect(vm.scrollLineIndex == 0)
        #expect(vm.activeLineIndices.isEmpty)
        vm.update(elapsedMs: 2950)
        #expect(vm.currentLineIndex == 0)
        #expect(vm.scrollLineIndex == 0)
        #expect(vm.emphasizedLineIndices == [0])
        vm.update(elapsedMs: 2999)
        #expect(vm.emphasizedLineIndices == [0])
        #expect(vm.scrollLineIndex == 0)
        vm.update(elapsedMs: 3000)
        #expect(vm.emphasizedLineIndices == [1])
        #expect(vm.currentLineIndex == 1)
        #expect(vm.scrollLineIndex == 1)
        vm.update(elapsedMs: 5000)
        #expect(vm.hasInstrumentalGap && vm.emphasizedLineIndices.isEmpty)
        vm.synchronizeSeekClock(to: 2)
        #expect(vm.emphasizedLineIndices == [0])
        #expect(vm.scrollLineIndex == 0)
        vm.synchronizeSeekClock(to: 2.95)
        #expect(vm.emphasizedLineIndices == [0])
        #expect(vm.currentLineIndex == 0)
        #expect(vm.scrollLineIndex == 0)
    }

    @Test func duetAndBackingDoNotReleaseTheLeadEarly() {
        func row(_ index: Int, _ start: Int, _ end: Int, _ agent: String, backing: Bool = false) -> LyricDisplayRow {
            LyricDisplayRow(sourceLineIndex: index, text: "Part", startMs: start, endMs: end,
                cueLine: nil, isSecondaryAgent: backing, speakerSide: .leading, agentId: agent)
        }
        let entries = LyricEmphasisTiming.entries(rows: [row(0, 0, 1000, "lead"),
            row(1, 500, 1500, "choir", backing: true), row(2, 1000, 2000, "duet"), row(3, 3000, 4000, "lead")])
        #expect(entries.first(where: { $0.index == 0 })?.end == 3000)
        #expect(entries.first(where: { $0.index == 1 })?.end == 1500)
        #expect(entries.first(where: { $0.index == 2 })?.end == 2000)
    }

    @Test func futureAndExpiredStandaloneBackingAreHidden() throws {
        let container = try AppContainer(inMemory: true, engine: FakePlaybackEngine())
        let vm = LyricsViewModel(songId: "backing", serverId: UUID(), lyricsService: container.lyricsService,
            playerService: container.playerService, playerState: container.playerState)
        vm.displayRows = [LyricDisplayRow(sourceLineIndex: 0, text: "Chorus", startMs: 1000, endMs: 2000,
            cueLine: nil, isSecondaryAgent: true, speakerSide: .leading)]
        vm.hasTimedPlayback = true
        vm.currentLineIndex = 0
        #expect(vm.shouldHideStandaloneBacking(at: 0))
        vm.activeLineIndices = [0]
        #expect(!vm.shouldHideStandaloneBacking(at: 0))
        vm.activeLineIndices = []
        #expect(vm.shouldHideStandaloneBacking(at: 0))
        vm.hasTimedPlayback = false
        #expect(!vm.shouldHideStandaloneBacking(at: 0))
    }

    @Test func embeddedChorusCanStartAtZero() {
        let words = [
            LyricDisplayWord(text: "lead", startMs: 500, endMs: 4_000, role: .main),
            LyricDisplayWord(text: "backing", startMs: 0, endMs: 1_500, role: .background),
            LyricDisplayWord(text: "untimed", startMs: 9_000, endMs: 9_000, role: .background)
        ]
        #expect(LyricsViewModel.backgroundCueBounds(words) == 0..<1_500)
    }

    @Test func embeddedChorusHasNoVisibleInkBeforeItsCue() throws {
        let container = try AppContainer(inMemory: true, engine: FakePlaybackEngine())
        let vm = LyricsViewModel(songId: "embedded", serverId: UUID(), lyricsService: container.lyricsService,
            playerService: container.playerService, playerState: container.playerState)
        vm.displayRows = [LyricDisplayRow(sourceLineIndex: 0, text: "Lead", startMs: 0, endMs: 3000,
            cueLine: nil, isSecondaryAgent: false, speakerSide: .leading,
            words: [.init(text: "Chorus", startMs: 1000, endMs: 2000, role: .background)])]
        vm.hasTimedPlayback = true
        func ink(at time: Int) throws -> Int {
            vm.karaokePlaybackMs = time
            let renderer = ImageRenderer(content: LyricsBackgroundClockBlock(viewModel: vm, index: 0,
                translation: "Translation", alignment: .leading, textAlignment: .leading,
                fontSize: 24, reduceMotion: true).frame(width: 300, height: 100).background(.black))
            let image = try #require(renderer.cgImage)
            var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let context = try #require(CGContext(data: &pixels, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return stride(from: 0, to: pixels.count, by: 4).filter { pixels[$0] > 20 }.count
        }
        vm.activeLineIndices = [0]
        #expect(try ink(at: 999) == 0)
        #expect(try ink(at: 1000) > 100)
        vm.activeLineIndices = []
        #expect(try ink(at: 1500) > 100)
        #expect(try ink(at: 1999) > 100)
        #expect(try ink(at: 2000) == 0)
        vm.userStartedScrolling()
        #expect(try ink(at: 2000) == 0)
        #expect(try ink(at: 0) == 0) // backward seek hides future chorus again
    }
}
