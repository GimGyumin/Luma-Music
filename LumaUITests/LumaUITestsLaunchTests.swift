// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

//
//  LumaUITestsLaunchTests.swift
//  LumaUITests
//

import XCTest

/// Starts the app once per UI configuration (appearance, orientation, …) and
/// keeps a screenshot of whatever the first screen shows.
final class LumaUITestsLaunchTests: XCTestCase {

    override class var runsForEachTargetApplicationUIConfiguration: Bool {
        true
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testLaunch() throws {
        let launched = XCUIApplication()
        launched.launch()
        keepScreenshot(of: launched, titled: "Launch Screen")
    }

    /// Attaches a screenshot to the test report and keeps it even when the run passes.
    @MainActor
    private func keepScreenshot(of target: XCUIApplication, titled title: String) {
        let capture = XCTAttachment(screenshot: target.screenshot())
        capture.name = title
        capture.lifetime = .keepAlways
        add(capture)
    }
}
