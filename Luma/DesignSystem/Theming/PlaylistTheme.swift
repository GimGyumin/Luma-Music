// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Cross-platform colour palette for the themed detail surfaces (Apple-Music direction) — reused across the
/// playlist / album / artist heroes and BOTH platforms (deliberately no `#if os`). It wraps a single resolved
/// `dominantColor` and produces the adaptive foreground palette; `PlaylistThemedBackground` consumes the same
/// theme for the blended background.
struct PlaylistTheme: Equatable, Sendable {
    /// Base theme color. `.clear` = not resolved yet → system-adaptive fallback (no blend).
    let dominantColor: Color

    init(dominantColor: Color) {
        self.dominantColor = dominantColor
    }

    var isThemed: Bool { dominantColor != .clear }
}
