// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import Testing
@testable import Luma

@Suite("Setup appearance")
@MainActor
struct OnboardingAppearanceTests {
    @Test("Setup headings wrap within small phone widths and large text sizes")
    func headingLayout() throws {
        for width in [280.0, 380.0] {
            for size in [DynamicTypeSize.large, .accessibility3] {
                let renderer = ImageRenderer(content:
                    SetupHeader(icon: "globe", title: "Choose Your Language",
                                subtitle: "You can change this later in system Settings.")
                        .frame(width: width)
                        .environment(\.dynamicTypeSize, size)
                )
                renderer.scale = 1
                let image = try #require(renderer.uiImage)
                #expect(abs(image.size.width - width) < 0.5)
                #expect(image.size.height > 150)
            }
        }
    }

    @Test("Continue maintains its touch target when disabled")
    func buttonLayout() throws {
        for enabled in [true, false] {
            let renderer = ImageRenderer(content:
                Button("Continue") {}
                    .buttonStyle(SetupPrimaryButtonStyle())
                    .disabled(!enabled)
                    .frame(width: 280)
            )
            renderer.scale = 1
            let image = try #require(renderer.uiImage)
            // The style is the system prominent button (51 pt in iOS 27); the
            // requirement is the HIG minimum touch target, not a fixed height.
            #expect(image.size.height >= 44)
            #expect(abs(image.size.width - 280) < 0.5)
        }
    }
}
