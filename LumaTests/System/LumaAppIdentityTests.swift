// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.

import Testing
@testable import Luma

@Suite("App display name")
struct LumaAppIdentityTests {
    @Test func betaBuildsCarryTheChannelInTheirName() {
        #expect(LumaAppIdentity.displayName == "Luma (Beta)")
        // Settings reads the bundle, so the Home Screen label and Settings agree.
        #expect(LumaAppIdentity.bundleDisplayName == LumaAppIdentity.displayName)
    }
}
