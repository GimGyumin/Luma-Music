// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import UIKit

// MARK: - Luma Design Tokens v2.0
// Brand: Luma Blue (#0A84FF light / #0A84FF dark)
// All colors are adaptive (light/dark) via Asset Catalog Color Sets.
// Asset Catalog entries must be created alongside this file (see spec below).

public enum LumaColors {
    
    // MARK: — Accent
    /// Primary brand color. CTA, active icons, progress bars.
    /// Light #0A84FF / Dark #0A84FF (see LumaAccent.colorset)
    public static let accent = Color("LumaAccent")
    
    /// Tinted background for badges, pills, active states.
    public static let accentBackground = Color("LumaAccentBackground")
    
    /// Neutral system-control accent for generic menus, checkmarks, disclosure actions and
    /// toolbar buttons. Brand blue stays opt-in through `accent`/`lumaAccent`; destructive
    /// roles keep the system red.
    public static var controlAccent: Color { .primary }

    /// System label / status colors for descriptions, guidance, and warnings.
    public enum SemanticLabel {
        public static var primary: Color {
            Color(uiColor: .label)
        }

        public static var secondary: Color {
            Color(uiColor: .secondaryLabel)
        }

        public static var tertiary: Color {
            Color(uiColor: .tertiaryLabel)
        }

        public static var destructive: Color {
            Color(uiColor: .systemRed)
        }
    }
    
    // MARK: — Structure
    public static let border = Color("LumaBorder")
}

// MARK: - Color(hex:) helper
extension Color {
    /// Builds an sRGB colour from a `RRGGBB` hex string. Any leading `#` (or other non-alphanumeric
    /// characters around the digits) is ignored; text that doesn't parse gives black.
    init(hex: String) {
        let digits = hex.trimmingCharacters(in: .alphanumerics.inverted)
        var packed: UInt64 = 0
        Scanner(string: digits).scanHexInt64(&packed)
        let rgb = [16, 8, 0].map { shift in Double((packed >> shift) & 0xFF) / 255 }
        self.init(red: rgb[0], green: rgb[1], blue: rgb[2])
    }
}

/*
 ┌─────────────────────────────────────────────────────────────────────────┐
 │  ASSET CATALOG SPEC — Colors.xcassets                                   │
 │  Create one Color Set per token. Set "Appearances" to "Any, Dark".      │
 ├──────────────────────────────────┬──────────────────┬───────────────────┤
 │  Color Set Name                  │  Light (Any)     │  Dark             │
 ├──────────────────────────────────┼──────────────────┼───────────────────┤
 │  LumaAccent                  │  #0A84FF         │  #0A84FF          │
 │  LumaAccentBackground        │  #EAF1FD         │  #0E1A30          │
 │  LumaAccentForeground        │  #1B55B8         │  #8FC0FF          │
 │  LumaAccentSecondary         │  #7FA8F5         │  #78B4FF          │
 │  LumaAccentText              │  #FFFFFF         │  #000000          │
 │  LumaBackgroundPrimary       │  #F5F7FF         │  #0F1420          │
 │  LumaBackgroundSecondary     │  #ECF0FB         │  #141B2A          │
 │  LumaBackgroundTertiary      │  #FFFFFF         │  #1B2335          │
 │  LumaTextPrimary/Secondary/Tertiary  │  (unused assets — code uses UIColor.label family) │
 │  LumaSeparator               │  #55AFF8 @ 12%   │  #55AFF8 @ 15%    │
 │  LumaBorder                  │  #55AFF8 @ 18%   │  #55AFF8 @ 22%    │
 └──────────────────────────────────┴──────────────────┴───────────────────┘
 
 NOTE — LumaAccent (Asset Catalog) is the brand accent for explicit CTAs,
 selected controls, and content links. Do not apply `.tint(LumaColors.accent)`
 at the WindowGroup or another container: toolbar buttons, navigation controls,
 and system alerts use the neutral `controlAccent`/system roles. Accent is
 opt-in per control.
 
 Replace any legacy hard-coded brand literals (#E22134, #6C47F5, #FF7F3F) with
 the tokens above. Destructive actions keep the system red; artwork-derived
 colors and status colors are content, not brand, and may stay varied.
 */
