// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
@testable import Luma

@Suite("HangulRomanization")
struct HangulRomanizationTests {
    @Test("romanizes Hangul syllables to Revised Romanization")
    func romanizesSyllables() {
        #expect(HangulRomanization.romanize("빌리진") == "bilrijin")
        #expect(HangulRomanization.romanize("아이유") == "aiyu")
        #expect(HangulRomanization.romanize("안녕") == "annyeong")
        #expect(HangulRomanization.romanize("한글") == "hangeul")
    }

    @Test("searchTokens emits the romanized form alongside Hangul")
    func searchTokensIncludeRomanization() {
        let tokens = HangulRomanization.searchTokens("아이유")
        #expect(tokens.contains("아이유"))
        #expect(tokens.contains("aiyu"))
    }

    @Test("folds case, diacritics and full-width glyphs")
    func foldsCaseDiacriticsWidth() {
        let tokens = HangulRomanization.searchTokens("BILLIE JEAN")
        #expect(tokens.contains("billie"))
        #expect(tokens.contains("jean"))
        #expect(HangulRomanization.key("  Clásicos!! ") == "clasicos")
        #expect(HangulRomanization.key("ＢＩＬＬＩＥ　ＪＥＡＮ") == "billie jean")
        // The spellings Apple's own matching treats as one: "and" for "&", no apostrophes.
        #expect(HangulRomanization.key("Simon & Garfunkel") == "simon and garfunkel")
        #expect(HangulRomanization.key("Guns N\u{2019} Roses") == "guns n roses")
    }

    @Test("emits McCune–Reischauer as well as Revised Romanization")
    func searchTokensIncludeMcCuneReischauer() {
        #expect(HangulRomanization.romanize("김규민", style: .mccuneReischauer) == "kimkyumin")
        #expect(HangulRomanization.searchTokens("김규민").contains("kimkyumin"))
        #expect(HangulRomanization.searchTokens("안녕").contains("annyong"))
    }

    @Test("index tokens carry 초성 so a typed initial-consonant query finds the entry")
    func indexTokensIncludeInitials() {
        #expect(HangulRomanization.initials("김규민") == "ㄱㄱㅁ")
        #expect(HangulRomanization.initials("방탄소년단") == "ㅂㅌㅅㄴㄷ")
        #expect(HangulRomanization.indexTokens("방탄소년단").contains("ㅂㅌㅅㄴㄷ"))
        #expect(HangulRomanization.indexTokens("빌리 진").contains("ㅂㄹㅈ"))
        #expect(HangulRomanization.indexTokens("마이클 잭슨").contains("ㅁㅇㅋㅈㅅ"))
        // A query word of two syllables must not expand to a two-character 초성 probe.
        #expect(!HangulRomanization.searchTokens("사랑").contains("ㅅㄹ"))
        #expect(HangulRomanization.searchTokens("ㅂㅌㅅㄴㄷ").contains("ㅂㅌㅅㄴㄷ"))
    }

    @Test("single Hangul syllables also carry the surname spellings catalogues use")
    func surnameVariants() {
        let tokens = HangulRomanization.searchTokens("김")
        #expect(tokens.contains("kim"))
        #expect(tokens.contains("gim"))
        #expect(HangulRomanization.searchTokens("이").contains("lee"))
    }

    @Test("Japanese hiragana, katakana and half-width kana fold to one token")
    func foldsJapaneseKana() {
        #expect(HangulRomanization.fold("さくら") == HangulRomanization.fold("サクラ"))
        #expect(HangulRomanization.fold("ｻｸﾗ") == HangulRomanization.fold("サクラ"))
        #expect(HangulRomanization.searchTokens("さくら").contains("サクラ"))
    }

    @Test("decomposed jamo input folds back to syllables")
    func foldsConjoiningJamo() {
        // U+1100 U+1161 U+11AB is 간 typed as conjoining jamo.
        #expect(HangulRomanization.fold("\u{1100}\u{1161}\u{11AB}") == "간")
    }
}
