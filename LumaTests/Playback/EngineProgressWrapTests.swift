// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Testing
@testable import Luma

@Suite("Engine progress wrap")
struct EngineProgressWrapTests {
    @Test func onlyAJumpBackToTheStartCountsAsAWrap() {
        #expect(
            PlayerService.didEngineProgressWrap(previous: 50, current: 0.2)
        )

        #expect(
            !PlayerService.didEngineProgressWrap(previous: 50, current: 45)
        )
    }
}
