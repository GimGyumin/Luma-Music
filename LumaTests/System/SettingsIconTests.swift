// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import Testing
@testable import Luma

@Suite("Settings icons")
@MainActor
struct SettingsIconTests {
    @Test("Settings symbols exist on the current platform", arguments: [
        "photo.on.rectangle.angled", "externaldrive.connected.to.line.below",
        "person.fill", "arrow.down", "waveform", "character.bubble.fill",
        "cpu.fill", "text.badge.plus", "gearshape.fill", "trash.fill", "key.fill"
    ])
    func symbolExists(_ name: String) {
        #expect(UIImage(systemName: name) != nil)
    }

    @Test("Settings tiles keep their size across appearance modes")
    func stableSize() throws {
        for scheme in [ColorScheme.light, .dark] {
            let renderer = ImageRenderer(content:
                SettingsIcon(systemImage: "gearshape.fill", color: .gray)
                    .environment(\.colorScheme, scheme)
            )
            renderer.scale = 1
            let image = try #require(renderer.uiImage)
            #expect(image.size == CGSize(width: 29, height: 29))
        }
    }
}
