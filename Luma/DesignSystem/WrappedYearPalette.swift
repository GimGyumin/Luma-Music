// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

nonisolated enum WrappedYearPalette {
    /// The three colours that theme `year`. Themes repeat every eight years, so a year
    /// always gets the same colours. Years without a slot (negative ones) use the brand theme.
    static func colors(for year: Int) -> [Color] {
        let slot = year % 8
        return themes.indices.contains(slot) ? themes[slot] : themes[brandSlot]
    }

    /// Index of the Luma identity theme, anchored on Luma Blue (#55AFF8).
    private static let brandSlot = 2

    /// One entry per `year % 8`. Apart from the brand theme they are deliberately varied.
    private static let themes: [[Color]] = [
        // warm sunset
        [rgb(1.000, 0.549, 0.259),   // #FF8C42 warm orange
         rgb(0.910, 0.365, 0.298),   // #E85D4C coral red
         rgb(0.976, 0.659, 0.145)],  // #F9A825 golden yellow
        // rose dusk
        [rgb(0.945, 0.271, 0.310),   // #F1454F bright red
         rgb(0.914, 0.118, 0.388),   // #E91E63 rose
         rgb(0.690, 0.063, 0.125)],  // #B01020 deep red
        // Luma identity (current brand)
        [rgb(0.333, 0.686, 0.973),   // #55AFF8 Luma Blue
         rgb(0.129, 0.298, 0.600),   // #214C99 deep blue
         rgb(0.561, 0.753, 1.000)],  // #8FC0FF soft blue
        // oceanic
        [rgb(0.000, 0.737, 0.831),   // #00BCD4 cyan
         rgb(0.000, 0.588, 0.533),   // #009688 teal
         rgb(0.161, 0.475, 1.000)],  // #2979FF electric blue
        // botanical
        [rgb(0.180, 0.490, 0.196),   // #2E7D32 forest green
         rgb(0.976, 0.659, 0.145),   // #F9A825 sunny yellow
         rgb(0.502, 0.796, 0.769)],  // #80CBC4 mint
        // midnight blue
        [rgb(0.129, 0.298, 0.600),   // #214C99 deep blue
         rgb(0.333, 0.686, 0.973),   // #55AFF8 Luma Blue
         rgb(0.047, 0.118, 0.243)],  // #0C1E3E near-black blue
        // flamingo
        [rgb(1.000, 0.420, 0.420),   // #FF6B6B coral pink
         rgb(0.914, 0.118, 0.388),   // #E91E63 rose red
         rgb(1.000, 0.439, 0.263)],  // #FF7043 sunset orange
        // storm with a blue spark
        [rgb(0.376, 0.490, 0.545),   // #607D8B stone gray
         rgb(0.333, 0.686, 0.973),   // #55AFF8 Luma Blue
         rgb(0.290, 0.365, 0.420)],  // slate
    ]

    private static func rgb(_ red: Double, _ green: Double, _ blue: Double) -> Color {
        Color(red: red, green: green, blue: blue)
    }
}
