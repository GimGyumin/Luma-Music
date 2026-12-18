// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import XCTest

/// Live catalog and CDN test. Start ci_scripts/ui_fixture_server.py --apple-artwork-fixture.
final class AppleStaticArtworkUITests: XCTestCase {
    @MainActor
    func testThriller40UsesNativeTallWithForceOff() async throws {
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:18765/__state"))
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              (try? JSONDecoder().decode(FixtureState.self, from: data).artworkFixture) == true else {
            throw XCTSkip("Start the fixture with --apple-artwork-fixture for the live Apple CDN check.")
        }

        let app = XCUIApplication()
        app.launchArguments = ["--luma-ui-testing", "--luma-seed-lyrics-fixture", "--luma-live-artwork-test",
                               "-luma.appLanguage", "en", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                               "-luma.visuals.forceImmersiveAlbums.v1", "NO"]
        app.launch()
        let searchTab = app.tabBars.buttons["Search"].firstMatch
        let search = app.searchFields.firstMatch
        if !search.exists {
            if searchTab.waitForExistence(timeout: 8) {
                searchTab.tap()
            } else {
                let searchButton = app.buttons["Search"].firstMatch
                if searchButton.waitForExistence(timeout: 4) { searchButton.tap() }
            }
        }
        XCTAssertTrue(search.waitForExistence(timeout: 12), app.debugDescription)
        search.tap()
        search.typeText("Thriller 40\n")
        let result = app.staticTexts["Thriller 40"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 12), app.debugDescription)
        result.tap()
        let tall = app.descendants(matching: .any)["album.artwork.tall"].firstMatch
        XCTAssertTrue(tall.waitForExistence(timeout: 12), app.debugDescription)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Thriller 40 native Tall"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private struct FixtureState: Decodable {
        let artworkFixture: Bool
    }
}
