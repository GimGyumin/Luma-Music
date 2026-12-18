// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Testing
import UIKit
@testable import Luma

@Suite("Phone interface rotation")
@MainActor
struct PhoneOrientationTests {
    @Test func delegateDoesNotOverrideLandscapeSupport() {
        let mask = LumaAppDelegate().application(UIApplication.shared, supportedInterfaceOrientationsFor: nil)
        if ProcessInfo.processInfo.isiOSAppOnMac {
            #expect(mask == .portrait)
        } else if UIDevice.current.userInterfaceIdiom == .pad {
            #expect(mask == .allButUpsideDown)
        } else {
            #expect(mask == .portrait)
            let delegate = LumaAppDelegate()
            delegate.setFullPlayerPresented(true)
            let mask = delegate.application(UIApplication.shared, supportedInterfaceOrientationsFor: nil)
            #expect(mask.contains(.portrait))
            #expect(mask.contains(.landscapeLeft))
            #expect(mask.contains(.landscapeRight))
            #expect(!mask.contains(.portraitUpsideDown))
        }
    }

    @Test func reopeningCancelsPendingPortraitReturn() async throws {
        let delegate = LumaAppDelegate()
        delegate.setFullPlayerPresented(true)
        delegate.setFullPlayerPresented(false)
        #expect(delegate.isFullPlayerPresented)
        delegate.setFullPlayerPresented(true)
        try await Task.sleep(for: .milliseconds(180))
        #expect(delegate.isFullPlayerPresented)
        delegate.setFullPlayerPresented(false)
        try await Task.sleep(for: .milliseconds(180))
        #expect(!delegate.isFullPlayerPresented)
    }
}
