// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Testing
@testable import Luma

@Suite("Artwork scene")
struct ArtworkSceneTests {
    @Test("Decoration time freezes while paused or hidden and resumes without a jump")
    func clockFreezes() {
        var clock = ArtworkSceneClock()
        clock.setRunning(true, now: 10)
        #expect(clock.sample(now: 12) == 2)
        clock.setRunning(false, now: 13)
        #expect(clock.sample(now: 200) == 3)
        clock.setRunning(true, now: 250)
        #expect(clock.sample(now: 251) == 4)
    }
}
