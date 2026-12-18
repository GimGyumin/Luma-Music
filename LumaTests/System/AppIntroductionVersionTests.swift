// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Testing
@testable import Luma

@Suite("First launch and update introduction")
struct AppIntroductionVersionTests {
    @Test func firstLaunchAndUpdatesRequireAcknowledgement() {
        let first = AppIntroductionVersion.identifier(version: "1.0", build: "100")
        #expect(AppIntroductionVersion.needsPresentation(seen: "", current: first))
        #expect(!AppIntroductionVersion.needsPresentation(seen: first, current: first))
        #expect(AppIntroductionVersion.needsPresentation(seen: first,
            current: AppIntroductionVersion.identifier(version: "1.0", build: "101")))
        #expect(AppIntroductionVersion.needsPresentation(seen: first,
            current: AppIntroductionVersion.identifier(version: "1.1", build: "100")))
    }
}
