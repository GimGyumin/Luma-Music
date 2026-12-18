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

@Suite("Chrome appearance ownership")
@MainActor
struct ChromeAppearanceTests {
    @Test func departingPageCannotClearNewPageChrome() {
        let chrome = ChromeAppearance()
        let first = UUID(), second = UUID()
        chrome.appear(id: first, scheme: .dark)
        chrome.appear(id: second, scheme: .dark)
        chrome.disappear(id: first)
        #expect(chrome.overrideColorScheme == .dark)
        chrome.update(id: first, scheme: .light)
        #expect(chrome.overrideColorScheme == .dark)
        chrome.disappear(id: second)
        #expect(chrome.overrideColorScheme == nil)
    }
}
