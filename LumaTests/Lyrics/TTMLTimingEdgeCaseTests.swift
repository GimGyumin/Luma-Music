// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Testing
@testable import Luma

/// TTML edge cases that the audit flagged as "suspected defects". Each fixture is the
/// smallest document that exercises one rule, so a parser change that breaks duet,
/// backing-vocal or ruby handling fails here instead of on a device.
struct TTMLTimingEdgeCaseTests {
    private static func document(_ body: String) throws -> LyricDocument {
        let ttml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <tt xmlns="http://www.w3.org/ns/ttml"
            xmlns:itunes="http://music.apple.com/lyric-ttml-internal"
            xmlns:ttm="http://www.w3.org/ns/ttml#metadata"
            xmlns:tts="http://www.w3.org/ns/ttml#styling"
            itunes:timing="Word" xml:lang="en">
          <head><metadata>
            <ttm:agent type="person" xml:id="v1"><ttm:name type="full">Lead</ttm:name></ttm:agent>
            <ttm:agent type="person" xml:id="v2"><ttm:name type="full">Guest</ttm:name></ttm:agent>
          </metadata></head>
          <body dur="3:00.000">
        \(body)
          </body>
        </tt>
        """
        return try AppleLyricTTMLParser.parse(string: ttml)
    }

    /// A backing span with only `begin` must borrow the enclosing phrase clock instead of
    /// collapsing to a zero-length word (which drops its highlight window).
    @Test func backgroundSpanWithoutEndInheritsPhraseEnd() throws {
        let doc = try Self.document("""
            <div begin="10" end="12">
              <p begin="10" end="12" itunes:key="L1" ttm:agent="v1">
                <span begin="10" end="10.5">Hi</span>
                <span ttm:role="x-bg" begin="10.6"><span begin="10.6">(oh)</span></span>
              </p>
            </div>
        """)
        let line = try #require(doc.allLines.first)
        let backing = try #require(line.backgroundWords.first)
        #expect(abs(backing.begin - 10.6) < 0.001)
        #expect(abs(backing.end - 12) < 0.001)
        #expect(!line.mainWords.isEmpty)
    }

    /// A syllable with only `begin` inside a timed phrase spans to the phrase end.
    @Test func beginOnlySyllableSpansToPhraseEnd() throws {
        let doc = try Self.document("""
            <div>
              <p begin="2" end="4" itunes:key="L2" ttm:agent="v1">
                <span begin="2">wait</span>
              </p>
            </div>
        """)
        let word = try #require(doc.allLines.first?.mainWords.first)
        #expect(abs(word.begin - 2) < 0.001)
        #expect(abs(word.end - 4) < 0.001)
    }

    /// Ruby readings belong to the base text: the reading is stored on the word and is not
    /// duplicated into the sung text.
    @Test func rubyReadingAttachesToBaseWithoutDuplicatingText() throws {
        let doc = try Self.document("""
            <div>
              <p begin="0" end="2" itunes:key="L3" ttm:agent="v1">
                <span tts:ruby="container" begin="0" end="2">漢字<span tts:ruby="text" begin="0" end="2">かんじ</span></span>
              </p>
            </div>
        """)
        let line = try #require(doc.allLines.first)
        #expect(line.words.contains { $0.ruby == "かんじ" })
        #expect(!line.displayText.contains("かんじ"))
        #expect(line.displayText.contains("漢字"))
    }

    @Test func groupedRubyPairsUseDocumentOrderWhenBaseClocksCoincide() throws {
        let doc = try Self.document("""
            <div><p begin="4" end="6"><span tts:ruby="container"><span tts:ruby="baseContainer"><span tts:ruby="base">東</span><span tts:ruby="base">京</span></span><span tts:ruby="textContainer"><span tts:ruby="text">とう</span><span tts:ruby="text">きょう</span></span></span></p></div>
            """)
        let words = try #require(doc.allLines.first).mainWords
        #expect(words.map(\.text) == ["東", "京"])
        #expect(words.map(\.ruby) == ["とう", "きょう"])
        #expect(words.map { $0.rubySegments.first?.begin } == [4, 4])
        #expect(words.map { $0.rubySegments.first?.end } == [6, 6])
    }

    /// `<audio lyricOffset>` is a seconds-based shift added to playback time.
    @Test func lyricOffsetIsParsedInSeconds() throws {
        let doc = try Self.document("""
            <div>
              <audio lyricOffset="1.5"/>
              <p begin="0" end="2" itunes:key="L4" ttm:agent="v1"><span begin="0" end="2">hi</span></p>
            </div>
        """)
        #expect(abs(doc.lyricOffset - 1.5) < 0.0001)
    }

    /// A translation layer must never leak into the sung line text.
    @Test func translationLayerStaysSeparateFromMainText() throws {
        let doc = try Self.document("""
            <div>
              <p begin="0" end="2" itunes:key="L5" ttm:agent="v1"><span begin="0" end="2">Hello</span></p>
            </div>
            <translations>
              <translation xml:lang="ko"><text for="L5">안녕</text></translation>
            </translations>
        """)
        let line = try #require(doc.allLines.first)
        #expect(line.displayText == "Hello")
        #expect(doc.translationsByLanguage["ko"]?["L5"]?.main == "안녕")
    }

    @Test func translationPrefersTheRequestedScriptBeforeOtherVariants() throws {
        var doc = try Self.document("""
            <div><p begin="1" end="3" itunes:key="L1">Text</p></div>
            <translations>
              <translation xml:lang="zh-CN"><text for="L1">歌词</text></translation>
              <translation xml:lang="zh-TW"><text for="L1">歌詞</text></translation>
            </translations>
        """)
        doc.selectTranslation(preferredLanguages: ["zh-Hant-HK"])
        #expect(doc.translationLanguage == "zh-TW")
        #expect(doc.translatedLines == ["歌詞"])
        doc.selectTranslation(preferredLanguages: ["zh_CN"])
        #expect(doc.translationLanguage == "zh-CN")
    }

    @Test func timedRubyAndRTLRemainSeparateFromAnOverlappingBackingVoiceAfterASeek() throws {
        let doc = try Self.document("""
            <div>
              <p begin="10" end="13" itunes:key="lead" ttm:agent="v1"><span tts:ruby="container" begin="10" end="12"><span tts:ruby="base" begin="10" end="12">東京</span><span tts:ruby="text" begin="10" end="11">とう</span><span tts:ruby="text" begin="11" end="12">きょう</span></span><span begin="12" end="13">שלום</span></p>
              <p begin="11" end="12.5" itunes:key="backing" ttm:agent="v2" ttm:role="x-bg"><span begin="11" end="12.5">echo</span></p>
            </div>
        """)
        let lines = LyricTimelineQuery.activeLines(in: doc, at: 11.5)
        #expect(lines.map(\.agentId) == ["v1", "v2"])
        #expect(lines.map(\.isBackgroundOnly) == [false, true])
        let lead = try #require(lines.first)
        #expect(lead.mainWords.map(\.text) == ["東京", "שלום"])
        let pronunciation = try #require(doc.pronunciation(for: lead))
        func reading(at time: Double) -> String? {
            pronunciation.words.first { time >= $0.begin && time < $0.end }?.text
        }
        #expect(reading(at: 12.5) == "שלום")
        #expect(reading(at: 11) == "きょう")
        #expect(reading(at: 10.5) == "とう")
        #expect(LyricTimelineQuery.activeLines(in: doc, at: 10.5).map(\.key) == ["lead"])
    }

    /// A paragraph whose only span is marked x-bg stays a backing-only row.
    @Test func backgroundOnlyParagraphKeepsBackgroundRole() throws {
        let doc = try Self.document("""
            <div>
              <p begin="5" end="6" itunes:key="L6" ttm:agent="v2" ttm:role="x-bg">
                <span begin="5" end="6">echo</span>
              </p>
            </div>
        """)
        let line = try #require(doc.allLines.first)
        #expect(line.isBackgroundOnly)
        #expect(line.mainWords.isEmpty)
    }

    /// Empty / whitespace-only documents are rejected instead of producing empty rows.
    @Test func blankDocumentThrows() {
        #expect(throws: (any Error).self) {
            try AppleLyricTTMLParser.parse(string: """
                <?xml version="1.0" encoding="UTF-8"?>
                <tt xmlns="http://www.w3.org/ns/ttml"><body><div>
                  <p begin="0" end="1"><span begin="0" end="1">   </span></p>
                </div></body></tt>
                """)
        }
    }
}
