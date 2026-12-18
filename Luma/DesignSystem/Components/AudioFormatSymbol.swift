// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Luma modifications Copyright (C) 2026 Kyumin
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Generic format glyphs. Third-party logos (the Dolby double-D, the Apple
/// Lossless mark) are trademarks and are not drawn; the format is named in text
/// next to the glyph instead. See LICENSE-AUDIT.md §Trademarks.
struct AudioFormatSymbol: View {
    let quality: AudioQualityKind
    let height: CGFloat

    var body: some View {
        Image(systemName: Self.systemName(for: quality))
            .resizable().scaledToFit()
            .frame(width: height * 1.45, height: height)
            .accessibilityHidden(true)
    }

    static func systemName(for quality: AudioQualityKind) -> String {
        switch quality {
        case .hiResLossless, .lossless: "waveform"
        case .dolbyAtmos, .dolby, .multichannel: "speaker.wave.3.fill"
        }
    }
}
