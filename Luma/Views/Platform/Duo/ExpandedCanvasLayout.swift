// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

// iPhone Duo support (iOS 27.1 SDK).
//
// Apple's guidance (HIG "Designing for iPhone Duo", Tech Talks 111461–111463):
// one app experience that adapts to the space the scene offers. Nothing here
// detects a device model or a pose. Views opt in through size classes
// (`LumaDashboardLayout.isExpandedPhoneCanvas`) and, where the screen is
// custom edge-to-edge UI, read the fold as a `.division` reserved region.
// Playback, lyrics, queue and navigation state live above these views, so
// folding to the outer display keeps everything as it was.

/// Where a vertical fold divides a view, in that view's own coordinates.
struct LumaVerticalFold: Equatable {
    var minX: CGFloat
    var maxX: CGFloat
    var isActive: Bool

    var width: CGFloat { maxX - minX }
}

extension GeometryProxy {
    /// The vertical `.division` reserved region inside this geometry (the
    /// iPhone Duo inner-display fold), or `nil` before iOS 27.1 and on displays
    /// without one.
    ///
    /// Inactive regions are included so columns do not jump while the device
    /// folds and unfolds; an inactive region can report a zero-sized frame, in
    /// which case a landscape canvas is split evenly at its centre. Horizontal
    /// divisions (a laptop-like pose) are ignored: scrolling content does not
    /// move around them. Directional geometry keeps the default `.mirrors`
    /// behaviour so the leading column stays leading in right-to-left layouts.
    func lumaVerticalFold() -> LumaVerticalFold? {
        guard #available(iOS 27.1, *) else { return nil }
        let divisions = reservedRegions(kind: .division, options: .includeInactive)
        if let region = divisions.first(where: { $0.frame.height > $0.frame.width }) {
            return LumaVerticalFold(minX: region.frame.minX, maxX: region.frame.maxX,
                                    isActive: region.isActive)
        }
        guard divisions.contains(where: { $0.frame.isEmpty }), size.width > size.height else { return nil }
        return LumaVerticalFold(minX: size.width / 2, maxX: size.width / 2, isActive: false)
    }
}

/// Two peer regions — a fixed header beside a scrolling list — for album and
/// playlist pages on the expanded iPhone canvas.
///
/// iOS 27.1+: `ArrangementView` with the split style. The system sizes the
/// regions around an active fold and may stack them when the proposal is tall,
/// so no axis is forced. Each region owns its own scrolling: an arrangement is
/// never placed inside a `ScrollView` or `List`, and it supplies layout only,
/// so the page stays inside its tab's `NavigationStack`.
/// Earlier systems: an even `HStack`, the same hierarchy and functionality.
struct LumaExpandedDetailSplit<Primary: View, Secondary: View>: View {
    private let primary: Primary
    private let secondary: Secondary

    init(@ViewBuilder primary: () -> Primary, @ViewBuilder secondary: () -> Secondary) {
        self.primary = primary()
        self.secondary = secondary()
    }

    var body: some View {
        if #available(iOS 27.1, *) {
            ArrangementView {
                primary
                    .splitArrangementLayoutRatio(0.5)
            } secondary: {
                secondary
            }
            .arrangementViewStyle(.split)
        } else {
            HStack(spacing: 0) {
                primary.frame(maxWidth: .infinity)
                secondary.frame(maxWidth: .infinity)
            }
        }
    }
}

/// The header half of an expanded detail page: a centred column that stays
/// vertically centred while it fits and scrolls on its own when it does not
/// (short split regions, larger Dynamic Type).
struct LumaExpandedHeaderColumn<Content: View>: View {
    private let content: (CGSize) -> Content

    init(@ViewBuilder content: @escaping (_ regionSize: CGSize) -> Content) {
        self.content = content
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                content(geometry.size)
                    .padding(.horizontal, LumaSpacing.xxl)
                    .padding(.vertical, LumaSpacing.l)
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

/// Sizes shared by the expanded-canvas layouts.
enum LumaExpandedCanvas {
    /// Artwork edge for a header region: large, but leaving room beneath it for
    /// the title, the play actions and the notes.
    static func headerArtworkEdge(for region: CGSize) -> CGFloat {
        let byWidth = region.width - 2 * LumaSpacing.xxl
        let byHeight = region.height * 0.46
        return max(120, min(byWidth * 0.72, byHeight, 420))
    }
}
