// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Combine
import AppIntents
import SwiftUI
import SwiftData
import SwiftSonic
import OSLog
import AVKit
import AVFoundation

extension FullPlayerView {
    var surfaceHeaderTopInset: CGFloat {
        max(playerTopInset - 41, 9)
    }

    var playerCoverHPadding: CGFloat {
        horizontalSizeClass == .regular ? Self.playerCoverHPaddingRegular : Self.playerCoverHPaddingCompact
    }

    var usesDesktopDetail: Bool {
        LumaWideLayout.usesDesktopDetail(horizontalSizeClass: horizontalSizeClass)
    }

    var usesPhoneLandscape: Bool {
        UIDevice.current.userInterfaceIdiom == .phone && verticalSizeClass == .compact
    }

    var usesWidePlayerLayout: Bool {
        LumaWideLayout.usesWidePlayerLayout(
            horizontalSizeClass: horizontalSizeClass,
            verticalSizeClass: verticalSizeClass
        )
    }

    /// The Music-style regular-canvas player: iPad at regular width, and the
    /// iPhone Duo inner display (an iPhone scene regular in both size classes).
    /// A large iPhone in landscape keeps the phone landscape columns.
    var usesIPadPlayerLayout: Bool {
        LumaDashboardLayout.usesRegularCanvas(horizontal: horizontalSizeClass, vertical: verticalSizeClass)
    }

    private var usesExpandedPhoneCanvas: Bool {
        LumaDashboardLayout.isExpandedPhoneCanvas(horizontal: horizontalSizeClass, vertical: verticalSizeClass)
    }

    /// iPhone Duo: with lyrics or the queue open, the sleeve and controls take
    /// the half before the fold and the panel the half after it, so neither
    /// crosses the fold (HIG: keep related elements together on one side).
    /// `nil` keeps the regular layout: no panel, no expanded phone canvas, no
    /// vertical fold, or a leading half too narrow for the controls column.
    func expandedFoldColumns(
        in surface: GeometryProxy,
        horizontalPadding: CGFloat,
        minimumColumnWidth: CGFloat
    ) -> (leadingWidth: CGFloat, gap: CGFloat)? {
        guard usesExpandedPhoneCanvas, let fold = surface.lumaVerticalFold() else { return nil }
        let leadingWidth = fold.minX - horizontalPadding
        guard leadingWidth >= minimumColumnWidth else { return nil }
        // The panel starts as far past the fold as the column ends before the
        // outer edge, which mirrors the margins around the fold.
        return (leadingWidth, fold.width + horizontalPadding)
    }

    var usesReferencePortraitLayout: Bool {
        !usesWidePlayerLayout && !usesPhoneLandscape && !typeSize.isAccessibilitySize
    }

    var usesLandscapeColumns: Bool {
        usesPhoneLandscape || (!usesIPadPlayerLayout && landscapeImmersiveArtwork != nil)
    }
}
