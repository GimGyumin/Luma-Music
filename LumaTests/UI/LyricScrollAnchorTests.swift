// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import SwiftUI
import Testing
@testable import Luma

@Suite("Lyric scroll anchor")
@MainActor
struct LyricScrollAnchorTests {
    @Test func landscapeAnchorKeepsMeasuredLyricsAboveTheBottomInset() {
        for viewport: CGFloat in [140, 180, 220, 300] {
            for row: CGFloat in [44, 88, 130, 180] {
                let anchor = LyricScrollGeometry.anchor(viewportHeight: viewport, bottomInset: 8, rowHeight: row)
                let top = (viewport - row) * anchor
                if row <= viewport - 8 {
                    #expect(top >= 0)
                    #expect(top + row <= viewport - 8 + 0.01)
                } else {
                    #expect(anchor == 0) // oversized translations start at the top and remain scrollable
                }
            }
        }
    }
}
