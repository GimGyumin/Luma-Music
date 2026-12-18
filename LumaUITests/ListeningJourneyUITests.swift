// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import XCTest

/// Uses a loopback fixture, actual sign-in/search/download services and the native UI.
/// Start ci_scripts/ui_fixture_server.py before running this test (CI does this automatically).
final class ListeningJourneyUITests: XCTestCase {
    @MainActor
    func testSignInSearchDownloadAndPlayWithoutServer() async throws {
        let baseURL = URL(string: "http://127.0.0.1:18765")!
        try await control("__reset", baseURL: baseURL)
        try await control("__hold_library", baseURL: baseURL)
        let app = XCUIApplication()
        app.launchArguments = ["--luma-ui-testing", "--luma-reset-onboarding",
            "-luma.appLanguage", "en", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
            "-luma.streaming.download", "matchStream", "-isAutoTranslateEnabled", "NO"]
        app.launch()
        let languageContinue = app.buttons["onboarding.language.continue"]
        XCTAssertTrue(languageContinue.waitForExistence(timeout: 20))
        languageContinue.tap()
        let url = app.textFields["onboarding.server.url"]
        XCTAssertTrue(url.waitForExistence(timeout: 10))
        url.tap()
        url.typeText(baseURL.absoluteString)
        app.buttons["onboarding.server.continue"].tap()
        let username = app.textFields["onboarding.server.username"]
        XCTAssertTrue(username.waitForExistence(timeout: 10))
        username.tap()
        username.typeText("fixture")
        let password = app.secureTextFields["onboarding.server.password"]
        password.tap()
        password.typeText("fixture")
        app.buttons["onboarding.server.continue"].tap()
        let warning = app.buttons["Continue Anyway"]
        if warning.waitForExistence(timeout: 2) { warning.tap() }
        // Album covers and translation languages are offered right after sign-in.
        let downloadLater = app.buttons["onboarding.step.skip"]
        XCTAssertTrue(downloadLater.waitForExistence(timeout: 20))
        downloadLater.tap()
        let welcome = app.buttons["onboarding.welcome.start"]
        XCTAssertTrue(welcome.waitForExistence(timeout: 20))
        welcome.tap()

        let loading = app.descendants(matching: .any)["luma.library.loading"].firstMatch
        let dashboard = app.descendants(matching: .any)["luma.home.dashboard"].firstMatch
        XCTAssertTrue(loading.waitForExistence(timeout: 5))
        XCTAssertFalse(dashboard.exists)
        try await control("__release_library", baseURL: baseURL)
        XCTAssertTrue(dashboard.waitForExistence(timeout: 15))
        XCTAssertFalse(loading.exists)
        verifyAccountAndServerNavigation(in: app)

        let search = app.searchFields.firstMatch
        if !search.exists {
            let searchButton = app.buttons["Search"].firstMatch
            XCTAssertTrue(searchButton.waitForExistence(timeout: 15), app.debugDescription)
            searchButton.tap()
        }
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("Luma Fixture\n")
        let track = app.buttons["search.song.play.fixture-track"]
        XCTAssertTrue(track.waitForExistence(timeout: 15))
        track.tap()
        let pause = app.buttons["Pause"].firstMatch
        XCTAssertTrue(pause.waitForExistence(timeout: 15))
        await fulfillment(of: [expectation(for: NSPredicate(format: "value == 'Playing'"), evaluatedWith: pause)], timeout: 15)
        pause.tap()
        app.buttons["search.song.more.fixture-track"].tap()
        app.buttons["search.song.download.fixture-track"].tap()
        // Wait for the actual completed-download state, not just a dispatched action.
        let downloaded = app.buttons["search.song.more.fixture-track"]
        let completed = NSPredicate(format: "value == 'Downloaded'")
        await fulfillment(of: [expectation(for: completed, evaluatedWith: downloaded)], timeout: 30)

        try await control("__offline", baseURL: baseURL)
        let before = try await mediaRequests(baseURL)
        track.tap()
        XCTAssertTrue(pause.waitForExistence(timeout: 15))
        await fulfillment(of: [expectation(for: NSPredicate(format: "value == 'Playing'"), evaluatedWith: pause)], timeout: 15)
        // The resolver must use the permanent download when every server endpoint fails.
        let after = try await mediaRequests(baseURL)
        XCTAssertEqual(before, after)
        pause.tap()
        app.terminate()
        try await control("__reset", baseURL: baseURL)
    }

    @MainActor
    private func verifyAccountAndServerNavigation(in app: XCUIApplication) {
        let sidebarProfile = app.buttons["ipad.sidebar.account"]
        let profile = sidebarProfile.isHittable ? sidebarProfile : app.buttons["luma.account.profile"]
        XCTAssertTrue(profile.waitForExistence(timeout: 5))
        profile.tap()

        let server = app.buttons["luma.account.server"]
        XCTAssertTrue(server.waitForExistence(timeout: 5))
        server.tap()
        let configuration = app.buttons["luma.server.configuration"]
        XCTAssertTrue(configuration.waitForExistence(timeout: 5))
        configuration.tap()
        let serverForm = app.navigationBars["Server Configuration"]
        XCTAssertTrue(serverForm.waitForExistence(timeout: 5))
        serverForm.buttons.firstMatch.tap()

        let serverPage = app.navigationBars["Server"]
        XCTAssertTrue(serverPage.waitForExistence(timeout: 5))
        serverPage.buttons.firstMatch.tap()

        let account = app.buttons["luma.account.details"]
        XCTAssertTrue(account.waitForExistence(timeout: 5))
        account.tap()
        XCTAssertTrue(app.buttons["Change Password"].waitForExistence(timeout: 5))
        app.navigationBars["Account"].buttons.firstMatch.tap()
        app.buttons["luma.account.sheet.close"].tap()
    }

    private func control(_ path: String, baseURL: URL) async throws {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.timeoutInterval = 5
        let (_, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
    }

    private func mediaRequests(_ baseURL: URL) async throws -> Int {
        let (data, _) = try await URLSession.shared.data(from: baseURL.appendingPathComponent("__state"))
        let state = try JSONDecoder().decode(FixtureState.self, from: data)
        return state.mediaRequests
    }
    private struct FixtureState: Decodable { let mediaRequests: Int }
}
