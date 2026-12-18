// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Testing
@testable import Luma

@Suite("Widget kind registration")
struct WidgetKindTests {
    @Test func fourDistinctKindsAreRegistered() {
        let kinds = [WidgetKind.nowPlaying, WidgetKind.pinned,
                     WidgetKind.recent, WidgetKind.recommendations]
        #expect(Set(kinds).count == 4)
        #expect(kinds == ["NowPlayingWidget", "PinnedWidget", "RecentWidget", "RecommendationsWidget"])
    }
}
