// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import XCTest

import UIKit

/// Run with ci_scripts/ui_fixture_server.py on port 18765.
final class NavigationStabilityUITests: XCTestCase {
    @MainActor
    func testIPadArtistAlbumOpensAndReopensFromShelf() async throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Requires an iPad destination.") }
        try await control("__reset")
        let app = launchFixture(extraArguments: ["-luma.appleMusic.artworkLookup", "NO"])
        let search = app.searchFields.firstMatch
        if !search.exists {
            let searchTab = app.tabBars.buttons["Search"].firstMatch
            if searchTab.waitForExistence(timeout: 5) {
                searchTab.tap()
            } else {
                tap(app.buttons["Search"].firstMatch)
            }
        }
        tap(search)
        search.typeText("Fixture Artist\n")
        tap(app.buttons["search.artist.open.fixture-artist"].firstMatch)
        let album = app.buttons["artist.album.fixture-album"].firstMatch
        let albumPage = app.scrollViews["album.ipad.content"].firstMatch

        for _ in 0..<2 {
            for _ in 0..<4 where !album.isHittable { app.swipeUp() }
            tap(album)
            XCTAssertTrue(albumPage.waitForExistence(timeout: 12), app.debugDescription)
            XCTAssertTrue(albumPage.staticTexts["Luma Fixture Track"].waitForExistence(timeout: 12), app.debugDescription)
            tap(app.navigationBars.firstMatch.buttons.firstMatch)
            XCTAssertTrue(albumPage.waitForNonExistence(timeout: 8))
            await fulfillment(of: [expectation(for: NSPredicate(format: "hittable == true"), evaluatedWith: album)], timeout: 8)
        }
        XCTAssertEqual(app.state, .runningForeground)
    }

    @MainActor
    func testIPadGoToAlbumReturnsToSearchResults() async throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Requires an iPad destination.") }
        try await control("__reset")
        let app = launchFixture(extraArguments: ["-luma.appleMusic.artworkLookup", "NO"])
        let field = app.searchFields.firstMatch
        if !field.exists { tap(app.buttons["Search"].firstMatch) }
        tap(field)
        field.typeText("Luma Fixture\n")
        let more = app.buttons["search.song.more.fixture-track"].firstMatch
        tap(more)
        tap(app.buttons["search.song.goToAlbum.fixture-track"].firstMatch)

        let albumPage = app.scrollViews["album.ipad.content"].firstMatch
        XCTAssertTrue(albumPage.staticTexts["Luma Fixture Track"].waitForExistence(timeout: 12), app.debugDescription)
        tap(app.navigationBars.firstMatch.buttons.firstMatch)
        XCTAssertTrue(albumPage.waitForNonExistence(timeout: 8))
        await fulfillment(of: [expectation(for: NSPredicate(format: "hittable == true"), evaluatedWith: more)], timeout: 8)
    }

    @MainActor
    func testIPadBackdropStaysStableAcrossLyricsAndQueue() async throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Requires an iPad destination.") }
        let orientation = XCUIDevice.shared.orientation
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = orientation }

        try await control("__reset")
        let app = launchFixture(extraArguments: ["-luma.visuals.immersiveAlbums", "YES"])
        let field = app.searchFields.firstMatch
        if !field.exists { tap(app.buttons["Search"].firstMatch) }
        tap(field)
        field.typeText("Luma Fixture\n")
        tap(app.buttons["search.song.play.fixture-track"])

        let mini = app.descendants(matching: .any)["Now Playing, Luma Fixture Track, Fixture Artist"].firstMatch
        XCTAssertTrue(mini.waitForExistence(timeout: 12), app.debugDescription)
        mini.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let lyrics = app.buttons["Lyrics"].firstMatch
        await fulfillment(of: [expectation(for: NSPredicate(format: "enabled == true AND hittable == true"),
                                           evaluatedWith: lyrics)], timeout: 12)
        tap(app.buttons["Pause"].firstMatch)
        XCTAssertTrue(app.buttons["Play"].firstMatch.waitForExistence(timeout: 6))

        let baseline = try backdropSamples(in: app)
        for panel in [lyrics, app.buttons["Queue"].firstMatch] {
            tap(panel)
            XCTAssertTrue(panel.isSelected)
            try assertBackdrop(in: app, matches: baseline)
            tap(panel)
            XCTAssertFalse(panel.isSelected)
            try assertBackdrop(in: app, matches: baseline)
        }
    }

    @MainActor
    private func assertBackdrop(in app: XCUIApplication, matches baseline: [UInt8],
                                file: StaticString = #filePath, line: UInt = #line) throws {
        let observed = try backdropSamples(in: app)
        for (expected, actual) in zip(baseline, observed) {
            XCTAssertLessThanOrEqual(abs(Int(expected) - Int(actual)), 5, file: file, line: line)
        }
    }

    @MainActor
    private func backdropSamples(in app: XCUIApplication) throws -> [UInt8] {
        let screenshot = try XCTUnwrap(app.screenshot().image.cgImage)
        return try [0.23, 0.48, 0.82].flatMap { height in
            // The far-left margin stays clear when the artwork moves into its column.
            let sample = try XCTUnwrap(screenshot.cropping(to: CGRect(
                x: Double(screenshot.width) * 0.02, y: Double(screenshot.height) * height,
                width: 8, height: 8
            )))
            var rgba = [UInt8](repeating: 0, count: 4)
            let didSample = rgba.withUnsafeMutableBytes { bytes in
                guard let context = CGContext(data: bytes.baseAddress, width: 1, height: 1,
                                              bitsPerComponent: 8, bytesPerRow: 4,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                return true
            }
            XCTAssertTrue(didSample)
            return Array(rgba.prefix(3))
        }
    }

    @MainActor
    func testQueueStaysOpenWhenDelayedLyricsAreUnavailable() async throws {
        try await control("__reset")
        try await control("__hold_empty_lyrics")
        addTeardownBlock { try await self.control("__reset") }
        let app = launchFixture()
        tap(app.tabBars.buttons["Search"])
        let field = app.searchFields.firstMatch
        tap(field)
        field.typeText("Luma Fixture\n")
        tap(app.buttons["search.song.play.fixture-track"])
        let mini = app.descendants(matching: .any)["Now Playing, Luma Fixture Track, Fixture Artist"].firstMatch
        XCTAssertTrue(mini.waitForExistence(timeout: 12), app.debugDescription)
        mini.coordinate(withNormalizedOffset: CGVector(dx: 0.24, dy: 0.5)).tap()
        let queue = app.buttons["Queue"].firstMatch
        tap(queue)
        XCTAssertTrue(queue.isSelected)

        try await control("__release_empty_lyrics")
        let lyrics = app.buttons["Lyrics"].firstMatch
        await fulfillment(of: [expectation(for: NSPredicate(format: "enabled == false"), evaluatedWith: lyrics)], timeout: 12)
        XCTAssertTrue(queue.isSelected, "Finishing an unrelated lyrics request must not close the queue")

        tap(app.buttons["Lossless"].firstMatch)
        tap(app.buttons["Audio Quality Settings"])
        let settings = app.navigationBars["Audio Quality"]
        XCTAssertTrue(settings.waitForExistence(timeout: 8), app.debugDescription)
        tap(settings.buttons["player.audio-quality.close"])
        await fulfillment(of: [expectation(for: NSPredicate(format: "hittable == true"), evaluatedWith: queue)], timeout: 8)
        XCTAssertTrue(queue.isSelected, "Closing audio settings should reveal the same player surface")
    }

    @MainActor
    func testSearchOpensWithoutFocusAndKeepsTheFieldAtTheTop() async throws {
        try await control("__reset")
        let app = launchFixture()
        let field = app.searchFields.firstMatch
        let keyboard = app.keyboards.firstMatch

        for _ in 0..<2 {
            tap(app.tabBars.buttons["Search"])
            XCTAssertTrue(field.waitForExistence(timeout: 8), app.debugDescription)
            let window = app.windows.firstMatch
            XCTAssertLessThan(field.frame.midY, window.frame.midY)
            XCTAssertFalse(keyboard.exists, "Opening the Search tab must leave the keyboard dismissed")
            tap(app.tabBars.buttons["Home"])
        }

        tap(app.tabBars.buttons["Search"])
        tap(field)
        field.typeText("Luma Fixture")
        XCTAssertLessThan(field.frame.midY, app.windows.firstMatch.frame.midY)
        XCTAssertEqual(app.searchFields.count, 1)
    }

    @MainActor
    func testSearchKeepsFocusWhileResultsUpdate() async throws {
        try await control("__reset")
        let app = launchFixture()
        tap(app.tabBars.buttons["Search"])
        let field = app.searchFields.firstMatch
        tap(field)
        field.typeText("Luma ")
        await fulfillment(of: [expectation(for: NSPredicate(format: "value BEGINSWITH %@", "Luma"),
            evaluatedWith: field)], timeout: 5)
        // No second tap: the original field must still own the keyboard after results update.
        field.typeText("Fixture")
        XCTAssertEqual(field.value as? String, "Luma Fixture")
        let keyboard = app.keyboards.firstMatch
        let wasShowingSoftwareKeyboard = keyboard.exists
        field.typeText("\n")
        XCTAssertTrue(app.buttons["search.song.play.fixture-track"].waitForExistence(timeout: 12))
        if wasShowingSoftwareKeyboard {
            XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5), "Submitting must not reopen the keyboard")
        }
    }

    @MainActor
    func testSearchAcceptsInputAfterRepeatedTabSwitches() async throws {
        try await control("__reset")
        let app = launchFixture()
        let tabs = app.tabBars.firstMatch
        let search = tabs.buttons["Search"]
        let home = tabs.buttons["Home"]
        for _ in 0..<3 {
            tap(search)
            let field = app.searchFields.firstMatch
            tap(field)
            XCTAssertEqual(app.searchFields.count, 1)
            field.typeText("Luma")
            await fulfillment(of: [expectation(for: NSPredicate(format: "value ENDSWITH %@", "Luma"),
                                               evaluatedWith: field)], timeout: 5)
            if !home.isHittable, let value = field.value as? String, value.contains("Luma") {
                field.typeText("\n")
            }
            tap(home)
        }

        tap(search)
        let field = app.searchFields.firstMatch
        tap(field)
        if let value = field.value as? String, value.contains("Luma") {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count))
        }
        field.typeText("Luma Fixture\n")
        XCTAssertTrue(app.buttons["search.song.play.fixture-track"].waitForExistence(timeout: 12),
                      app.debugDescription)
    }

    @MainActor
    func testAccountSettingsKeepsItsNavigation() async throws {
        try await control("__reset")
        let app = launchFixture()
        tap(app.buttons["Account"].firstMatch)
        tap(app.buttons["Settings"].firstMatch)
        let music = app.navigationBars["Music"]
        XCTAssertTrue(music.waitForExistence(timeout: 8), app.debugDescription)
        let popped = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: music)
        popped.isInverted = true
        await fulfillment(of: [popped], timeout: 2)
        tap(app.buttons["Audio Quality"].firstMatch)
        XCTAssertTrue(app.navigationBars["Audio Quality"].waitForExistence(timeout: 8), app.debugDescription)
    }

    @MainActor
    private func launchFixture(extraArguments: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--luma-ui-testing", "--luma-seed-lyrics-fixture",
            "-luma.appLanguage", "en", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
            "-luma.lyrics.source", "embedded"] + extraArguments
        app.launch()
        return app
    }

    @MainActor
    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 16), element.debugDescription)
        element.tap()
    }

    nonisolated private func control(_ path: String) async throws {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:18765/\(path)")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 5
        let (_, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
    }
}
