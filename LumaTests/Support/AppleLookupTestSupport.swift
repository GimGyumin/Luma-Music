// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import Foundation
import Testing
@testable import Luma

/// Apple lookup is off by default in the app. Suites that exercise it turn it on
/// for the test process only (a registered default is never written to disk).
/// Returns false in UI-testing launches, where lookups stay blocked.
@discardableResult
func enableAppleLookupForTests() -> Bool {
    UserDefaults.standard.register(defaults: [AppleArtworkNetworkAccess.lookupKey: true])
    return AppleArtworkNetworkAccess.isEnabled
}

@Suite("Apple lookup default")
struct AppleLookupDefaultTests {
    @Test func lookupIsOffUntilTheListenerTurnsItOn() {
        #expect(AppleArtworkNetworkAccess.lookupByDefault == false)
    }
}
