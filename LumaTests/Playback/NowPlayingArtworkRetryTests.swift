// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import Luma

@Suite("Lock screen cover retry")
struct NowPlayingArtworkRetryTests {
    @Test func theFirstRetryIsQuickAndTheWaitsOnlyGrow() {
        let delays = (1...NowPlayingService.maximumArtworkRetryAttempts).map(NowPlayingService.artworkRetryDelay(afterFailure:))
        #expect(delays.first.map { $0 <= 5 } == true)
        #expect(delays == delays.sorted())
        #expect(delays.last.map { $0 <= 120 } == true)
    }

    @Test func aFailureCountOutsideTheTableStaysInsideIt() {
        #expect(NowPlayingService.artworkRetryDelay(afterFailure: 0) == NowPlayingService.artworkRetryDelays.first)
        #expect(NowPlayingService.artworkRetryDelay(afterFailure: 99) == NowPlayingService.artworkRetryDelays.last)
    }
}
