// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import UIKit

/// Apple Music–style cover atmosphere: vertical gradient + soft material veil.
struct CoverAtmosphereBackground: View {
    let top: Color
    let mid: Color
    let bottom: Color
    var isThemed: Bool
    var isLight: Bool = false

    private var systemBackground: Color {
        Color(UIColor.systemBackground)
    }

    var body: some View {
        Group {
            if isThemed {
                ZStack {
                    LinearGradient(
                        colors: [top, mid, bottom],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    // Soft material so Liquid Glass / chrome blend like Music.
                    Rectangle()
                        .fill(.ultraThinMaterial)
                        .opacity(isLight ? 0.22 : 0.14)
                        .allowsHitTesting(false)
                }
            } else {
                systemBackground
            }
        }
        .ignoresSafeArea()
        .animation(LumaAnimation.theme, value: isThemed)
        .animation(LumaAnimation.theme, value: top)
    }
}
