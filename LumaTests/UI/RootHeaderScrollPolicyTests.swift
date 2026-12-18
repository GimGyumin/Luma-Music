// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import CoreFoundation
import Observation
import Testing
@testable import Luma

@Suite("Root header scroll policy")
@MainActor
struct RootHeaderScrollPolicyTests {
    @Test func keepsTheHeaderWhileInsideTheTopBand() {
        #expect(RootHeaderScrollPolicy.nextState(isScrolled: false, offset: 7) == nil)
        #expect(RootHeaderScrollPolicy.nextState(isScrolled: true, offset: 7) == nil)
    }

    @Test func hidesAfterLeavingTheBand() {
        #expect(RootHeaderScrollPolicy.nextState(isScrolled: false, offset: 9) == true)
    }

    @Test func restoresOnlyAtTheScrollEdge() {
        #expect(RootHeaderScrollPolicy.nextState(isScrolled: true, offset: RootHeaderScrollPolicy.restoreThreshold) == false)
        #expect(RootHeaderScrollPolicy.nextState(isScrolled: true, offset: 0) == false)
        #expect(RootHeaderScrollPolicy.nextState(isScrolled: true, offset: -12) == false)
        #expect(RootHeaderScrollPolicy.nextState(isScrolled: false, offset: -12) == nil)
    }

    @Test func theBandPreventsBounceChatter() {
        // A pull-to-refresh bounce can move the offset above and below the hide
        // threshold while the header is already hidden. The policy must keep the
        // hidden state until the content actually reaches the scroll edge.
        var isScrolled = false
        for offset: CGFloat in [4, 7, 6] {
            if let next = RootHeaderScrollPolicy.nextState(isScrolled: isScrolled, offset: offset) {
                isScrolled = next
            }
        }
        #expect(!isScrolled)
        #expect(RootHeaderScrollPolicy.nextState(isScrolled: isScrolled, offset: 9) == true)
        isScrolled = true
        for offset: CGFloat in [8, 7, 8] {
            if let next = RootHeaderScrollPolicy.nextState(isScrolled: isScrolled, offset: offset) {
                isScrolled = next
            }
            #expect(isScrolled == true)
        }
        #expect(RootHeaderScrollPolicy.nextState(isScrolled: isScrolled, offset: 0) == false)
    }
}

@Suite("Root header state")
@MainActor
struct RootHeaderStateTests {
    /// The owner holds the state without reading it, so scrolling must not
    /// invalidate a view that only passes it on.
    @Test func passingTheStateOnDoesNotObserveScrolling() {
        let header = RootHeaderState()
        nonisolated(unsafe) var ownerInvalidated = false
        nonisolated(unsafe) var toolbarInvalidated = false
        withObservationTracking { _ = AccountProfileToolbarModifier(header: header) } onChange: { ownerInvalidated = true }
        withObservationTracking { _ = header.isScrolled } onChange: { toolbarInvalidated = true }
        header.isScrolled = true
        #expect(!ownerInvalidated)
        #expect(toolbarInvalidated)
    }
}
