// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import XCTest

/// Run against the loopback Subsonic fixture in ci_scripts/ui_fixture_server.py.
final class PortraitLyricsAppearanceCheck: XCTestCase {
    @MainActor
    func testTranslationAndPronunciationSurviveReopening() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--luma-ui-testing", "--luma-seed-lyrics-fixture",
            "-luma.appLanguage", "en", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
            "-luma.visuals.immersiveAlbums", "YES", "-isAutoTranslateEnabled", "NO", "-targetLanguage", "en"]
        app.launchEnvironment["LUMA_TEST_PLAYER_SURFACE"] = "lyrics"
        app.launch()
        tap(app.tabBars.buttons["Search"])
        let search = app.searchFields.firstMatch
        tap(search)
        search.typeText("Luma Fixture\n")
        tap(app.buttons["search.song.play.fixture-track"])
        let mini = app.descendants(matching: .any)["Now Playing, Luma Fixture Track, Fixture Artist"].firstMatch
        XCTAssertTrue(mini.waitForExistence(timeout: 12), app.debugDescription)
        mini.coordinate(withNormalizedOffset: CGVector(dx: 0.24, dy: 0.5)).tap()
        let translate = app.buttons["lyrics.layers"]
        XCTAssertTrue(translate.waitForExistence(timeout: 16), app.debugDescription)
        XCTAssertLessThan(translate.frame.midX, 60)
        XCTAssertGreaterThanOrEqual(translate.frame.width, 43)
        attach("Portrait lyrics")
        translate.tap()
        tap(app.buttons["Show translation"])
        translate.tap()
        tap(app.buttons["Show pronunciation"])
        assertLayersVisible(in: app)
        attach("Both lyric layers visible")
        translate.tap()
        XCTAssertTrue(app.buttons["Hide translation"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["Hide pronunciation"].exists)
        attach("Translation and pronunciation menu")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.24)).tap()

        tap(app.buttons["Close player"])
        XCTAssertTrue(mini.waitForExistence(timeout: 8))
        mini.coordinate(withNormalizedOffset: CGVector(dx: 0.24, dy: 0.5)).tap()
        assertLayersVisible(in: app)
        attach("Layers restored after reopening")
        tap(translate)
        XCTAssertTrue(app.buttons["Hide translation"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["Hide pronunciation"].exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.24)).tap()
        let queue = app.buttons["Queue"].firstMatch
        let lyrics = app.buttons["Lyrics"].firstMatch
        let pause = app.buttons["Pause"].firstMatch
        XCTAssertTrue(pause.waitForExistence(timeout: 6))
        let transportFrame = pause.frame
        tap(queue)
        XCTAssertTrue(translate.waitForNonExistence(timeout: 5))
        XCTAssertTrue(queue.isSelected)
        XCTAssertEqual(pause.frame, transportFrame)
        attach("Queue with shared background")
        tap(queue)
        XCTAssertFalse(queue.isSelected)
        XCTAssertEqual(pause.frame, transportFrame)
        attach("Artwork after returning from queue")
        tap(queue)
        tap(lyrics)
        assertLayersVisible(in: app)
        XCTAssertEqual(pause.frame, transportFrame)

        tap(pause)
        let play = app.buttons["Play"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 6))
        // Consecutive taps retarget the cover without replacing the transport.
        queue.tap()
        queue.tap()
        lyrics.tap()
        XCTAssertTrue(lyrics.isSelected)
        XCTAssertTrue(translate.waitForExistence(timeout: 6))
        XCTAssertEqual(play.frame, transportFrame)
        assertLayersVisible(in: app)
        attach("Lyrics after rapid paused transitions")
    }

    @MainActor
    private func tap(_ control: XCUIElement) {
        XCTAssertTrue(control.waitForExistence(timeout: 16), control.debugDescription)
        control.tap()
    }

    @MainActor
    private func assertLayersVisible(in app: XCUIApplication) {
        let translations = ["Sing with me", "Walk slowly", "We'll meet again"]
        let pronunciations = ["Hamkke noraehae", "Cheoncheonhi georeoga", "Dasi mannal geoya"]
        for candidates in [translations, pronunciations] {
            let predicate = NSCompoundPredicate(orPredicateWithSubpredicates: candidates.map {
                NSPredicate(format: "label CONTAINS %@", $0)
            })
            XCTAssertTrue(app.descendants(matching: .any).matching(predicate).firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        }
    }

    @MainActor
    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
