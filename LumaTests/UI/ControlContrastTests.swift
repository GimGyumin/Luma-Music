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

@Suite("Control contrast")
@MainActor
struct ControlContrastTests {
    @Test func blackOrWhiteAlwaysChoosesHigherContrast() {
        for color in [Color.black, .white, .red, .green, .blue, .gray, .yellow] {
            let luminance = LumaColors.sRGBLuminance(of: color)!
            let white = LumaColors.contrastRatio(luminance, 1)
            let black = LumaColors.contrastRatio(luminance, 0)
            #expect(LumaColors.prefersLightControl(on: color) == (white > black))
        }
    }
}
