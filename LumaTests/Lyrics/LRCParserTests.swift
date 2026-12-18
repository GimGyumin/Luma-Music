// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import SwiftSonic
@testable import Luma

@Suite("LRCParser")
struct LRCParserTests {
    @Test func parseSynced_basicTimestamps() {
        let lrc = """
        [ti:Test]
        [00:17.12] Hello world
        [01:02.5] Second line
        [02:03.456] Third
        """
        let lines = LRCParser.parseSynced(lrc)
        #expect(lines.count == 3)
        #expect(lines[0].value == "Hello world")
        #expect(lines[0].start == 17_120)
        #expect(lines[1].value == "Second line")
        #expect(lines[1].start == 62_500)
        #expect(lines[2].value == "Third")
        #expect(lines[2].start == 123_456)
    }

    @Test func parseSynced_multipleTimestampsOnOneLine() {
        let lrc = "[00:10.00][00:20.00] Chorus"
        let lines = LRCParser.parseSynced(lrc)
        #expect(lines.count == 2)
        #expect(lines[0].start == 10_000)
        #expect(lines[1].start == 20_000)
        #expect(lines[0].value == "Chorus")
        #expect(lines[1].value == "Chorus")
    }

    @Test func parseSynced_appliesTheFileOffsetTag() {
        // The LRC convention: a positive offset moves the lyrics earlier, so it is subtracted.
        let lrc = """
        [offset:+250]
        [00:10.00] One
        [00:20.00] Two
        """
        let lines = LRCParser.parseSynced(lrc)
        #expect(lines.map(\.start) == [9_750, 19_750])
    }

    @Test func parseSynced_negativeOffsetMovesLyricsLater() {
        let lrc = "[offset:-500]\n[00:01.00] One"
        #expect(LRCParser.parseSynced(lrc).first?.start == 1_500)
    }

    @Test func parseSynced_offsetNeverPutsALineBeforeTheStart() {
        let lrc = "[offset:5000]\n[00:01.00] One\n[00:30.00] Two"
        #expect(LRCParser.parseSynced(lrc).map(\.start) == [0, 25_000])
    }

    @Test func parseEnhanced_offsetAlsoMovesWordCues() {
        let lrc = "[offset:+100]\n[00:10.00]<00:10.00>Hel<00:10.50>lo"
        let parsed = LRCParser.parseEnhanced(lrc)
        #expect(parsed.lines.first?.start == 9_900)
        #expect(parsed.cueLines.first?.cue.map(\.start) == [9_900, 10_400])
        #expect(parsed.cueLines.first?.cue.last?.end == nil)
    }

    @Test func parsePlain_dropsMetadataTagsButKeepsSectionLabels() {
        let lines = LRCParser.parsePlain("[ti:Song]\n[ar:Artist]\n[Chorus]\nSing it\n[offset:0]")
        #expect(lines.map(\.value) == ["[Chorus]", "Sing it"])
    }

    @Test func parsePlain_splitsNonEmptyLines() {
        let lines = LRCParser.parsePlain("A\n\nB\n  C  ")
        #expect(lines.map(\.value) == ["A", "B", "C"])
        #expect(lines.allSatisfy { $0.start == nil })
    }

    @Test func parseEnhanced_plainLRC_staysLineOnly() {
        // No word stamps → line-level only, NO interpolation.
        let lrc = """
        [01:23.45] Hello world
        [01:25.00] Second line
        """
        let parsed = LRCParser.parseEnhanced(lrc)
        #expect(parsed.lines.count == 2)
        #expect(parsed.cueLines.isEmpty)
        #expect(parsed.lines[0].value == "Hello world")
        #expect(parsed.lines[0].start == 83_450)
    }

    @Test func parseEnhanced_ELRC_createsWordCues() {
        // ELRC: explicit word stamps → word-level karaoke cues.
        let lrc = "[01:23.45]<01:23.45>Hel<01:23.80>lo world<01:24.10>"
        let parsed = LRCParser.parseEnhanced(lrc)
        #expect(parsed.lines.count == 1)
        #expect(parsed.lines[0].value == "Hello world")
        #expect(parsed.lines[0].start == 83_450)

        #expect(parsed.cueLines.count == 1)
        let cue = parsed.cueLines[0]
        #expect(cue.cue.count == 2)
        #expect(cue.cue[0].value == "Hel")
        #expect(cue.cue[0].start == 83_450)
        #expect(cue.cue[0].end == 83_800)
        #expect(cue.cue[1].value == "lo world")
        #expect(cue.cue[1].start == 83_800)
        #expect(cue.cue[1].end == 84_100)
        // Trailing empty segment after last stamp is skipped.
    }

    @Test func parseEnhanced_ELRC_lastWordEndNil() {
        // Last word's end may be nil → filled by lookahead downstream.
        let lrc = "[00:10.00]<00:10.00>One<00:10.50>Two"
        let parsed = LRCParser.parseEnhanced(lrc)
        #expect(parsed.cueLines.count == 1)
        let cues = parsed.cueLines[0].cue
        #expect(cues.count == 2)
        #expect(cues[0].value == "One")
        #expect(cues[0].end == 10_500)
        #expect(cues[1].value == "Two")
        #expect(cues[1].end == nil)
    }

    @Test func parseEnhanced_cueIndexMatchesLinePositionWithPlainLines() {
        // A plain line before a word-stamped one: the cues belong to line 1, not line 0.
        let lrc = "[00:00.50]Intro\n[00:05.00]<00:05.00>Hello <00:05.50>world"
        let parsed = LRCParser.parseEnhanced(lrc)
        #expect(parsed.lines.map(\.value) == ["Intro", "Hello world"])
        #expect(parsed.cueLines.count == 1)
        #expect(parsed.cueLines[0].index == 1)
        #expect(parsed.lines[parsed.cueLines[0].index].value == parsed.cueLines[0].value)
    }

    @Test func parseEnhanced_cueIndexFollowsSortedOrder() {
        // Source order differs from time order; each cue line must point at its sorted row.
        let lrc = "[00:20.00]<00:20.00>Late\n[00:05.00]<00:05.00>Early\n[00:10.00]Middle"
        let parsed = LRCParser.parseEnhanced(lrc)
        #expect(parsed.lines.map(\.value) == ["Early", "Middle", "Late"])
        for cueLine in parsed.cueLines {
            #expect(parsed.lines[cueLine.index].value == cueLine.value)
            #expect(parsed.lines[cueLine.index].start == cueLine.start)
        }
    }

    @Test func parseEnhanced_repeatedTimestampsShiftWordCues() {
        let lrc = "[00:10.00][01:20.00]<00:10.00>Sing<00:10.50>along"
        let parsed = LRCParser.parseEnhanced(lrc)
        #expect(parsed.lines.map(\.start) == [10_000, 80_000])
        #expect(parsed.cueLines.map(\.index) == [0, 1])
        #expect(parsed.cueLines[1].cue.map(\.start) == [80_000, 80_500])
        #expect(parsed.cueLines[1].cue.first?.end == 80_500)
    }
}
