// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Testing
@testable import Luma

@Suite("Prepared next-item buffering")
struct PreparedNextBufferPolicyTests {
    @Test func aLocalFileNeedsNoForwardBuffer() {
        #expect(PreparedNextBufferPolicy.forwardBuffer(isLocal: true, isLimited: false, isWireless: true) == 0)
    }

    @Test func aLocalOutputKeepsTheExistingDepth() {
        #expect(PreparedNextBufferPolicy.forwardBuffer(isLocal: false, isLimited: false, isWireless: false) == 5)
        #expect(PreparedNextBufferPolicy.forwardBuffer(isLocal: false, isLimited: true, isWireless: false) == 5)
    }

    @Test func aWirelessRouteBuffersPastTheReceiversOwnReservoir() {
        let unmetered = PreparedNextBufferPolicy.forwardBuffer(isLocal: false, isLimited: false, isWireless: true)
        let metered = PreparedNextBufferPolicy.forwardBuffer(isLocal: false, isLimited: true, isWireless: true)
        #expect(unmetered >= PreparedNextBufferPolicy.airPlayReceiverBufferSeconds * 5)
        #expect(metered > unmetered)
    }

    @Test func theAirPlayLatencyFloorMatchesThePublishedMinimum() {
        // owntone publishes `latencyMin 11025`, which is 250 ms at 44.1 kHz.
        #expect(abs(PreparedNextBufferPolicy.airPlayLatencySeconds - 11025.0 / 44_100.0) < 0.0001)
    }
}
