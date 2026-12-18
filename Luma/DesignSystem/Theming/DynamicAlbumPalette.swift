// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Dynamic album page palette (background + WCAG text stops) derived from artwork.
/// Built on `AlbumColorAnalyzer` / `ArtworkPalette`, then refined for page / player / a11y modes.
struct DynamicAlbumPalette: Equatable, Sendable {
    enum Appearance: String, Sendable {
        case light
        case dark
        case increasedContrast
    }

    let background: Color
    let text1: Color
    let text2: Color
    let text3: Color
    let text4: Color
    let packedBackground: Int
    var appearance: Appearance = .dark
}

import UIKit
