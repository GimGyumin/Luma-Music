// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

nonisolated enum AppIntroductionVersion {
    static let storageKey = "luma.introduction.seenVersion"
    static var current: String {
        identifier(version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0",
                   build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0")
    }
    static func identifier(version: String, build: String) -> String { "\(version) (\(build))" }
    static func needsPresentation(seen: String, current: String) -> Bool {
        #if DEBUG
        // A UI-test launch starts from an empty store, so `seen` never matches and this
        // introduction would cover the first screen of every fresh build — which is why the
        // onboarding, first-run and navigation tests could not reach the UI they assert on.
        // `--luma-show-introduction` keeps the introduction itself testable.
        if ProcessInfo.processInfo.arguments.contains("--luma-ui-testing"),
           !ProcessInfo.processInfo.arguments.contains("--luma-show-introduction") { return false }
        #endif
        return seen != current
    }
}
