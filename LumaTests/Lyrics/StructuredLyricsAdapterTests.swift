// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic
import Testing
@testable import Luma

/// Pins OpenSubsonic songLyrics → `LyricDocument` adaptation for duet/backing input.
/// The adapter indexes cues once and orders merged words by (begin, source order);
/// these tests fail if either guarantee regresses.
struct StructuredLyricsAdapterTests {
    private static func cue(_ start: Int, _ value: String, end: Int? = nil, byteStart: Int = 0) -> LyricCue {
        LyricCue(start: start, end: end, value: value, byteStart: byteStart, byteEnd: byteStart + value.utf8.count)
    }

    private static func lyrics(
        lines: [Line],
        cueLines: [CueLine],
        agents: [LyricsAgent] = []
    ) -> StructuredLyrics {
        StructuredLyrics(lang: "en", synced: true, line: lines, agents: agents, cueLine: cueLines)
    }

    @Test func equalTimestampsKeepSourceOrder() {
        // Lead and backing begin on the same millisecond; the merge must not reorder them.
        let structured = Self.lyrics(
            lines: [Line(value: "Hello world", start: 0)],
            cueLines: [
                CueLine(index: 0, start: 0, value: "Hello world", agentId: "v1",
                        cue: [Self.cue(0, "Hello "), Self.cue(500, "world")]),
                CueLine(index: 0, start: 0, value: "(oh)", agentId: "bg1",
                        cue: [Self.cue(0, "(oh)", end: 900)])
            ],
            agents: [LyricsAgent(id: "v1", role: "main"), LyricsAgent(id: "bg1", role: "bg")]
        )

        let document = StructuredLyricsAdapter.document(from: structured)
        let line = document.sections.first?.lines.first
        #expect(line?.displayText == "Hello world")
        #expect(line?.mainWords.map(\.text) == ["Hello ", "world"])
        #expect(line?.backgroundWords.map(\.text) == ["(oh)"])
        let begins = line?.words.map(\.begin) ?? []
        #expect(begins == begins.sorted())
    }

    @Test func backgroundOnlyCueLineKeepsBackgroundRole() {
        let structured = Self.lyrics(
            lines: [Line(value: "(echo)", start: 1000)],
            cueLines: [
                CueLine(index: 0, start: 1000, end: 2000, value: "(echo)", agentId: "bg1",
                        cue: [Self.cue(1000, "(echo)", end: 2000)])
            ],
            agents: [LyricsAgent(id: "bg1", role: "bg")]
        )

        let document = StructuredLyricsAdapter.document(from: structured)
        let line = document.sections.first?.lines.first
        #expect(line?.isBackgroundOnly == true)
        #expect(line?.mainWords.isEmpty == true)
    }

    @Test func cueEndIsPreservedForWordTiming() {
        let structured = Self.lyrics(
            lines: [Line(value: "one two", start: 0)],
            cueLines: [
                CueLine(index: 0, start: 0, end: 1500, value: "one two", agentId: "v1",
                        cue: [Self.cue(0, "one ", end: 700), Self.cue(700, "two", end: 1500)])
            ],
            agents: [LyricsAgent(id: "v1", role: "main")]
        )

        let document = StructuredLyricsAdapter.document(from: structured)
        let line = document.sections.first?.lines.first
        #expect(line?.end == 1.5)
        #expect(line?.words.map(\.end) == [0.7, 1.5])
        #expect(document.timing == .word)
    }

    @Test func untimedLineStillProducesOneRow() {
        let structured = Self.lyrics(
            lines: [Line(value: "no timing", start: nil)],
            cueLines: []
        )

        let document = StructuredLyricsAdapter.document(from: structured)
        #expect(document.sections.first?.lines.count == 1)
        #expect(document.sections.first?.lines.first?.begin == nil)
    }

    @Test func translationLayerIsNotPrimary() {
        let translation = StructuredLyrics(lang: "ko", synced: true, line: [], kind: .translation)
        let main = StructuredLyrics(lang: "en", synced: true, line: [], kind: .main)
        #expect(translation.isPrimaryLayer == false)
        #expect(main.isPrimaryLayer)
    }
}
