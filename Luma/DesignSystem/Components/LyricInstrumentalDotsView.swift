// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Three-dot instrumental indicator, sampled from media time so pause/seek are exact.
struct LyricInstrumentalDotsView: View {
    let progress: Double
    var isActive = true
    var elapsedMs: Double = 0
    var durationMs: Double = 0
    var isIntro = false
    var allowsMotion = true
    var compactIntro = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let performance = LyricGapDots.sample(elapsed: elapsedMs, duration: durationMs,
            isIntro: isIntro, allowsMotion: !reduceMotion && allowsMotion)
        HStack(spacing: compactIntro ? 8 : 12) {
            ForEach(0..<3, id: \.self) { index in
                Circle().fill(.white)
                    .opacity(performance.dotLevels[index])
                    .frame(width: 11, height: 11)
            }
        }
        .scaleEffect(performance.groupScale, anchor: compactIntro ? .leading : .center)
        .opacity(isActive ? performance.groupOpacity : 0)
        .padding(.horizontal, compactIntro ? 0 : 16)
        .padding(.top, 14)
        .padding(.bottom, compactIntro ? 6 : 14)
        .accessibilityLabel(String(localized: "Instrumental", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        .accessibilityValue("\(Int((min(1, max(0, progress)) * 100).rounded())) percent")
    }
}
