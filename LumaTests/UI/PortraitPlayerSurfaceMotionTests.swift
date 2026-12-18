// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.

import Testing
@testable import Luma

@Suite("PortraitPlayerSurfaceMotion")
struct PortraitPlayerSurfaceMotionTests {
    @Test func returningToTheCoverUsesTheFastNonOvershootingCurve() {
        #expect(PortraitPlayerSurfaceMotion.artwork(toward: .player) == PortraitPlayerSurfaceMotion.artworkReturn)
    }

    @Test func leavingTheCoverKeepsTheContinuousSpring() {
        #expect(PortraitPlayerSurfaceMotion.artwork(toward: .lyrics) == PortraitPlayerSurfaceMotion.artwork)
        #expect(PortraitPlayerSurfaceMotion.artwork(toward: .queue) == PortraitPlayerSurfaceMotion.artwork)
    }

    @Test func thetwoDirectionsAreDistinct() {
        #expect(PortraitPlayerSurfaceMotion.artworkReturn != PortraitPlayerSurfaceMotion.artwork)
    }
}
