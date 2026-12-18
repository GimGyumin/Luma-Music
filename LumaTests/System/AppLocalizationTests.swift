// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import Luma

@Suite("App localization")
struct AppLocalizationTests {
    @Test("Explicit app languages resolve independently of the device language")
    func languageResources() {
        let english = Locale(identifier: "en")
        let korean = Locale(identifier: "ko")
        #expect(String(localized: "Review Onboarding", bundle: AppUILanguage.localizationBundle(for: english), locale: english) == "Review Onboarding")
        #expect(String(localized: "Review Onboarding", bundle: AppUILanguage.localizationBundle(for: korean), locale: korean) == "온보딩 다시 보기")
        #expect(String(localized: "Use server defaults", bundle: AppUILanguage.localizationBundle(for: english), locale: english) == "Use server defaults")
        #expect(String(localized: "Use server defaults", bundle: AppUILanguage.localizationBundle(for: korean), locale: korean) == "서버 기본 설정 사용")
    }

    @Test("Playback diagnostics use the selected Korean localization")
    func playbackDiagnostics() {
        let korean = Locale(identifier: "ko")
        let bundle = AppUILanguage.localizationBundle(for: korean)
        #expect(String(localized: "Spatial audio", bundle: bundle, locale: korean) == "공간 음향")
        #expect(String(localized: "Loudness source", bundle: bundle, locale: korean) == "음량 보정 정보 출처")
        #expect(String(localized: "Measured throughput", bundle: bundle, locale: korean) == "측정된 전송 속도")
    }

    @Test("Replay counts use a singular in English and counters in Korean", arguments: [
        ("en", 1, "1 play", "1 artist", "1 album"),
        ("en", 12, "12 plays", "12 artists", "12 albums"),
        ("ko", 1, "1회 재생", "아티스트 1명", "1개 앨범"),
        ("ko", 12, "12회 재생", "아티스트 12명", "12개 앨범")
    ])
    func replayCounts(language: String, count: Int, plays: String, artists: String, albums: String) {
        let locale = Locale(identifier: language)
        let bundle = AppUILanguage.localizationBundle(for: locale)
        #expect(String(localized: "\(count) plays", bundle: bundle, locale: locale) == plays)
        #expect(String(localized: "\(count) artists", bundle: bundle, locale: locale) == artists)
        #expect(String(localized: "\(count) albums", bundle: bundle, locale: locale) == albums)
    }
}
