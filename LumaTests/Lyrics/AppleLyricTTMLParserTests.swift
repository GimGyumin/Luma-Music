// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
@testable import Luma

@Suite("LyricTime")
struct LyricTimeTests {
    @Test func parsesSecondsFractional() {
        #expect(LyricTime.parse("44.554") == 44.554)
    }

    @Test func parsesMinutesSeconds() {
        #expect(abs((LyricTime.parse("1:11.512") ?? 0) - 71.512) < 0.0001)
        #expect(abs((LyricTime.parse("01:11.512") ?? 0) - 71.512) < 0.0001)
    }

    @Test func parsesOffsetTimeMetrics() {
        // TTML2 §12.3.1: <time-count> fraction? metric, with h/m/s/ms/f/t.
        #expect(abs((LyricTime.parse("2.5s") ?? 0) - 2.5) < 0.0001)
        #expect(abs((LyricTime.parse("1.5m") ?? 0) - 90) < 0.0001)
        #expect(abs((LyricTime.parse("250ms") ?? 0) - 0.25) < 0.0001)
        #expect(abs((LyricTime.parse("1h") ?? 0) - 3600) < 0.0001)
    }

    @Test func parsesFrameAndTickMetricsAgainstTheDocumentParameters() {
        // Default frame rate is 30 and tick rate is frameRate × subFrameRate (TTML2 §7.2.5, §7.2.10).
        #expect(abs((LyricTime.parse("45f") ?? 0) - 1.5) < 0.0001)
        #expect(abs((LyricTime.parse("60t") ?? 0) - 2.0) < 0.0001)

        var timing = LyricTimingParameters()
        timing.frameRate = 25
        timing.subFrameRate = 2
        timing.tickRate = 1000
        #expect(abs((LyricTime.parse("50f", timing: timing) ?? 0) - 2.0) < 0.0001)
        #expect(abs((LyricTime.parse("2000t", timing: timing) ?? 0) - 2.0) < 0.0001)
    }

    @Test func parsesClockTimeWithFramesAndSubFrames() {
        // hh:mm:ss:ff[.ss]
        #expect(abs((LyricTime.parse("00:01:02:15") ?? 0) - 62.5) < 0.0001)
        // One sub-frame is 1/(subFrameRate × frameRate) of a second.
        var timing = LyricTimingParameters()
        timing.subFrameRate = 10
        #expect(abs((LyricTime.parse("00:01:02:15.1", timing: timing) ?? 0) - 62.5033) < 0.001)
        #expect(abs((LyricTime.parse("1:02:03") ?? 0) - 3723) < 0.0001)
    }

    @Test func rejectsValuesThatAreNotTimeExpressions() {
        #expect(LyricTime.parse("") == nil)
        #expect(LyricTime.parse("abc") == nil)
        #expect(LyricTime.parse("-1s") == nil)
        #expect(LyricTime.parse("1:2:3:4:5") == nil)
    }

    @Test func readsTheDocumentTimingParameters() {
        var attributes = ["frameRate": "25", "subFrameRate": "2", "tickRate": "1000"]
        let timing = LyricTimingParameters { attributes[$0] }
        #expect(timing.frameRate == 25)
        #expect(timing.subFrameRate == 2)
        #expect(timing.tickRate == 1000)

        // No ttp:tickRate: the default is frameRate × subFrameRate.
        attributes.removeValue(forKey: "tickRate")
        #expect(LyricTimingParameters { attributes[$0] }.tickRate == 50)

        // 29.97 = 30 × 1000/1001.
        let ntsc = LyricTimingParameters { $0 == "frameRateMultiplier" ? "1000 1001" : ($0 == "frameRate" ? "30" : nil) }
        #expect(abs(ntsc.frameRate - 29.970_029_97) < 0.0001)
    }
}

@Suite("AppleLyricTTMLParser")
struct AppleLyricTTMLParserTests {
    @Test func parsesSnippet_agentsRolesLeadingSilenceAndXBG() throws {
        let url = LumaTestResources.fixture("Fixtures/SyntheticDuetSnippet.ttml", sourceFile: #filePath)
        let data = try Data(contentsOf: url)
        let doc = try AppleLyricTTMLParser.parse(data: data)

        #expect(doc.language == "en")
        #expect(doc.timing == .word)
        #expect(abs(doc.leadingSilence - 0.260) < 0.0001)
        #expect(doc.songwriters == ["Test Writer"])
        #expect(doc.agents["v1"]?.name == "Test Singer")
        #expect(doc.agents["v2"] != nil)
        #expect(abs((doc.duration ?? 0) - 310.507) < 0.001)

        let lines = doc.allLines
        #expect(lines.count >= 2)

        let chorus = try #require(lines.first)
        #expect(chorus.agentId == "v1")
        #expect(chorus.mainWords.contains(where: { $0.text.contains("lighter") }))
        #expect(!chorus.backgroundWords.isEmpty)
        let allBackground = chorus.backgroundWords.allSatisfy { $0.role.isBackground }
        #expect(allBackground)
        #expect(chorus.backgroundWords.first?.text.contains("When") == true)

        let duet = try #require(lines.last)
        #expect(duet.agentId == "v2")
        #expect(duet.words.allSatisfy { !$0.role.isBackground })
    }

    @Test func preservesSpacesBetweenPrettyPrintedSpans() throws {
        // Newlines/indent between </span> and <span> must become a word space.
        let ttml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <tt xmlns="http://www.w3.org/ns/ttml"
            xmlns:itunes="http://music.apple.com/lyric-ttml-internal"
            xmlns:ttm="http://www.w3.org/ns/ttml#metadata"
            itunes:timing="Word" xml:lang="en">
          <body>
            <div>
              <p begin="1.0" end="3.0">
                <span begin="1.0" end="1.5">This</span>
                <span begin="1.5" end="2.5">one's</span>
                <span begin="2.5" end="3.0">mine</span>
              </p>
            </div>
          </body>
        </tt>
        """
        let doc = try AppleLyricTTMLParser.parse(string: ttml)
        let line = try #require(doc.allLines.first)
        #expect(line.displayText == "This one's mine")
        #expect(line.words.map(\.text) == ["This ", "one's ", "mine"]
            || line.words.map(\.text) == ["This ", "one's", " mine"]
            || line.words.reduce("") { $0 + $1.text }.contains("This one's"))
    }

    @Test func parsesTimingParametersAndFrameClockTimes() throws {
        // A frame-based clock and ttp:frameRate on <tt>: the line starts at 5 s + 15 frames at 30 fps.
        let ttml = """
        <tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttp="http://www.w3.org/ns/ttml#parameter"
            ttp:frameRate="30" ttp:subFrameRate="1">
          <body dur="60s">
            <div>
              <p begin="00:00:05:15" end="00:00:07:00">Frame timed</p>
              <p begin="00:00:20:00" end="00:00:22:00">Second</p>
            </div>
          </body>
        </tt>
        """
        let doc = try AppleLyricTTMLParser.parse(string: ttml)
        let lines = doc.allLines
        #expect(lines.count == 2)
        #expect(abs((lines[0].begin ?? 0) - 5.5) < 0.0001)
        #expect(abs((lines[0].end ?? 0) - 7.0) < 0.0001)
    }

    @Test func durWinsWhenItEndsBeforeTheEndAttribute() throws {
        // TTML2 §12.2.2: with both, the interval is the lesser of dur and end − begin.
        let ttml = """
        <tt xmlns="http://www.w3.org/ns/ttml">
          <body dur="60s">
            <div>
              <p begin="00:00:10.0" end="00:00:14.0" dur="00:00:02.0">Short</p>
              <p begin="00:00:30.0" end="00:00:32.0" dur="00:00:05.0">Long</p>
            </div>
          </body>
        </tt>
        """
        let doc = try AppleLyricTTMLParser.parse(string: ttml)
        let lines = doc.allLines
        #expect(abs((lines[0].end ?? 0) - 12.0) < 0.0001)
        #expect(abs((lines[1].end ?? 0) - 32.0) < 0.0001)
    }

    @Test func translationXBG_isSeparatedFromMainText() throws {
        // Requirement: <span ttm:role="x-bg"> inside <translation><text>
        // must NEVER be merged into the main translation string.
        let ttml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <tt xmlns="http://www.w3.org/ns/ttml"
            xmlns:itunes="http://music.apple.com/lyric-ttml-internal"
            xmlns:ttm="http://www.w3.org/ns/ttml#metadata"
            itunes:timing="Word" xml:lang="en">
          <body>
            <div>
              <p begin="1.0" end="3.0" itunes:key="L17">
                <span begin="1.0" end="3.0">I love you more than he</span>
                <span ttm:role="x-bg">
                  <span begin="2.0" end="3.0">(Take you anywhere)</span>
                </span>
              </p>
            </div>
          </body>
          <translations>
            <translation xml:lang="ko">
              <text for="L17">
                내가 저 사람보다 널 더 사랑해
                <span ttm:role="x-bg">(어디든 데려갈게)</span>
              </text>
            </translation>
          </translations>
        </tt>
        """
        let doc = try AppleLyricTTMLParser.parse(string: ttml)
        let translation = try #require(doc.translations["L17"])
        #expect(translation.main == "내가 저 사람보다 널 더 사랑해")
        #expect(translation.background == "(어디든 데려갈게)")

        // Aligned arrays keep the split too.
        let lines = doc.translatedLines
        let backgrounds = doc.backgroundTranslatedLines
        #expect(lines.count == 1)
        #expect(backgrounds.count == 1)
        #expect(lines[0] == "내가 저 사람보다 널 더 사랑해")
        #expect(backgrounds[0] == "(어디든 데려갈게)")
    }

    @Test func translationXBG_usesOwnBeginEndTiming() throws {
        // Requirement: use the x-bg span's OWN begin/end, not the main line's.
        let ttml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <tt xmlns="http://www.w3.org/ns/ttml"
            xmlns:itunes="http://music.apple.com/lyric-ttml-internal"
            xmlns:ttm="http://www.w3.org/ns/ttml#metadata"
            itunes:timing="Word" xml:lang="en">
          <body>
            <div>
              <p begin="10.0" end="20.0" itunes:key="L1">
                <span begin="10.0" end="20.0">main</span>
                <span ttm:role="x-bg">
                  <span begin="15.0" end="20.0">(Take you anywhere)</span>
                </span>
              </p>
            </div>
          </body>
          <translations>
            <translation xml:lang="ko">
              <text for="L1">
                메인
                <span ttm:role="x-bg">
                  <span begin="1:25.645" end="1:26.097">(Take</span>
                  <span begin="1:26.097" end="1:26.377">you</span>
                  <span begin="1:26.377" end="1:28.466">anywhere)</span>
                </span>
              </text>
            </translation>
          </translations>
        </tt>
        """
        let doc = try AppleLyricTTMLParser.parse(string: ttml)
        let translation = try #require(doc.translations["L1"])
        #expect(translation.main == "메인")
        #expect(translation.background == "(Take you anywhere)")
        // Aggregated span range from the translation's own timed sub-spans.
        let expectedBegin = 85.645
        let expectedEnd = 88.466
        #expect(abs((translation.backgroundBegin ?? 0) - expectedBegin) < 0.001)
        #expect(abs((translation.backgroundEnd ?? 0) - expectedEnd) < 0.001)
    }

    @Test func ignoresPrettyPrintingWhitespaceWhenXMLSpaceIsPreserved() throws {
        let ttml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <tt xmlns="http://www.w3.org/ns/ttml" xmlns:itunes="http://music.apple.com/lyric-ttml-internal"
            itunes:timing="Word" xml:lang="en" xml:space="preserve">
          <body><div><p begin="1" end="2">
            <span begin="1.0" end="1.5">heart</span>
            <span begin="1.5" end="2.0">breaker</span>
          </p></div></body>
        </tt>
        """
        let doc = try AppleLyricTTMLParser.parse(string: ttml)
        let line = try #require(doc.allLines.first)
        #expect(line.displayText == "heartbreaker")
        #expect(line.words.map(\.text) == ["heart", "breaker"])
    }

    @Test func keepsGluedSyllableSpansWithoutInventingSpace() throws {
        let ttml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <tt xmlns="http://www.w3.org/ns/ttml" xmlns:itunes="http://music.apple.com/lyric-ttml-internal"
            xmlns:ttm="http://www.w3.org/ns/ttml#metadata" itunes:timing="Word" xml:lang="en">
          <body><div><p begin="1" end="2">
            <span begin="1.0" end="1.5">heart</span><span begin="1.5" end="2.0">breaker</span>
          </p></div></body>
        </tt>
        """
        let doc = try AppleLyricTTMLParser.parse(string: ttml)
        let line = try #require(doc.allLines.first)
        #expect(line.displayText == "heartbreaker")
    }

    @Test func activeWordsFilterByRole() throws {
        let ttml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <tt xmlns="http://www.w3.org/ns/ttml"
            xmlns:itunes="http://music.apple.com/lyric-ttml-internal"
            xmlns:ttm="http://www.w3.org/ns/ttml#metadata"
            itunes:timing="Word" xml:lang="en">
          <body>
            <div>
              <p begin="1.0" end="3.0" ttm:agent="v1">
                <span begin="1.0" end="2.5">lead</span>
                <span ttm:role="x-bg">
                  <span begin="2.0" end="3.0">(bg)</span>
                </span>
              </p>
            </div>
          </body>
        </tt>
        """
        let doc = try AppleLyricTTMLParser.parse(string: ttml)
        let line = try #require(doc.allLines.first)
        let at = 2.2
        let main = LyricTimelineQuery.activeWords(in: line, at: at, role: .main)
        let bg = LyricTimelineQuery.activeWords(in: line, at: at, role: .background)
        #expect(main.count == 1)
        #expect(bg.count == 1)
        #expect(LyricTimelineQuery.progress(for: main[0], at: at) > 0)
    }

    @Test func translationResolvesXMLIDAliasOfAnItunesKeyedLine() throws {
        // Apple keys lines with itunes:key; provider documents may add xml:id and have the
        // translation refer to that instead. The translation must still find its line.
        let ttml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <tt xmlns="http://www.w3.org/ns/ttml"
            xmlns:itunes="http://music.apple.com/lyric-ttml-internal"
            xmlns:ttm="http://www.w3.org/ns/ttml#metadata"
            itunes:timing="Word" xml:lang="en">
          <body>
            <div>
              <p begin="1.0" end="3.0" itunes:key="L1" xml:id="line-1">
                <span begin="1.0" end="3.0">Hello</span>
              </p>
            </div>
          </body>
          <translations>
            <translation xml:lang="ko">
              <text for="line-1">안녕</text>
            </translation>
          </translations>
        </tt>
        """
        let doc = try AppleLyricTTMLParser.parse(string: ttml)
        #expect(doc.translations["L1"]?.main == "안녕")
        #expect(doc.translatedLines == ["안녕"])
    }

    @Test func ignoresContradictoryZeroContainerTimestampsWhenParagraphsHaveValidTiming() throws {
        let ttml = """
        <tt xmlns="http://www.w3.org/ns/ttml">
          <body dur="00:00.000"><div begin="00:08.346" end="00:00.000">
            <p begin="00:08.346" end="00:10.670"><span begin="00:08.346" end="00:09.002">Opening</span></p>
          </div></body>
        </tt>
        """
        let document = try AppleLyricTTMLParser.parse(string: ttml)
        let line = try #require(document.allLines.first)
        #expect(document.duration == nil)
        #expect(line.begin == 8.346)
        #expect(line.end == 10.670)
        #expect(line.words.map(\.text) == ["Opening"])
        #expect(line.words.map(\.end) == [9.002])
    }

    @Test func preservesIndividualRubyWindowsAndBidirectionalDocumentOrder() throws {
        let ttml = """
        <tt xmlns="http://www.w3.org/ns/ttml" xmlns:tts="http://www.w3.org/ns/ttml#styling">
          <body><div>
            <p begin="1s" end="4s"><span tts:ruby="container"><span tts:ruby="base" begin="1s" end="2s">東京</span><span tts:ruby="textContainer" begin="1s" end="2s"><span tts:ruby="text" begin="1s" end="1.4s">とう</span><span tts:ruby="delimiter">(</span><span tts:ruby="text" begin="1.4s" end="2s">きょう</span></span></span> <span begin="2s" end="3s">שלום</span> <span begin="3s" end="4s">مَرْحَبًا</span></p>
          </div></body>
        </tt>
        """
        let document = try AppleLyricTTMLParser.parse(string: ttml)
        let line = try #require(document.allLines.first)
        #expect(line.words.map(\.text).joined() == "東京 שלום مَرْحَبًا")
        let pronunciation = try #require(document.pronunciation(for: line))
        #expect(pronunciation.words.prefix(2).map(\.text) == ["とう", "きょう "])
        #expect(pronunciation.words.prefix(2).map(\.begin) == [1, 1.4])
        #expect(pronunciation.words.prefix(2).map(\.end) == [1.4, 2])
        #expect(pronunciation.words.dropFirst(2).map(\.text).joined() == "שלום مَرْحَبًا")
    }

    @Test func humanTranslationOutranksLaterAutomaticLayer() throws {
        // Apple can ship a machine layer next to a submitted one; document order must not
        // decide which text the reader sees.
        func ttml(_ firstIsHuman: Bool) -> String {
            let human = """
              <translation xml:lang="ko">
                <text for="L1">사람</text>
              </translation>
            """
            let automatic = """
              <translation xml:lang="ko" itunes:automaticallyCreated="true">
                <text for="L1">자동</text>
              </translation>
            """
            return """
            <?xml version="1.0" encoding="UTF-8"?>
            <tt xmlns="http://www.w3.org/ns/ttml"
                xmlns:itunes="http://music.apple.com/lyric-ttml-internal"
                xmlns:ttm="http://www.w3.org/ns/ttml#metadata"
                itunes:timing="Word" xml:lang="en">
              <body>
                <div>
                  <p begin="1.0" end="3.0" itunes:key="L1">
                    <span begin="1.0" end="3.0">Hello</span>
                  </p>
                </div>
              </body>
              <translations>
                \(firstIsHuman ? human : automatic)
                \(firstIsHuman ? automatic : human)
              </translations>
            </tt>
            """
        }
        #expect(try AppleLyricTTMLParser.parse(string: ttml(true)).translations["L1"]?.main == "사람")
        #expect(try AppleLyricTTMLParser.parse(string: ttml(false)).translations["L1"]?.main == "사람")
        #expect(try AppleLyricTTMLParser.parse(string: ttml(true)).translations["L1"]?.automaticallyCreated == false)
    }
}
