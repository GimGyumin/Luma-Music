// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// An edge-to-edge cover whose lower edge dissolves into the page color: playlist heroes and the
/// artist "About" page.
///
/// The blurred copy is flattened with `drawingGroup()`, so it is rendered once per cover instead of
/// on every frame. The color gradient is deliberately left out of that bitmap: inside it, a page
/// color that resolves late would jump to its final value while the page background still animates,
/// and the hero's last rows would show as a hard seam above the first section.
struct PlaylistThemedBackground: View {
    /// How much of the cover the melt takes. Positions run from the top (0) to the bottom (1).
    enum Melt {
        case standard, soft

        var colorStart: CGFloat { self == .soft ? 0.90 : 0.82 }
        var maskStart: CGFloat { self == .soft ? 0.91 : 0.84 }
        var blurRadius: CGFloat { self == .soft ? 9 : 16 }
    }

    let coverArtId: String?
    let coverImage: PlatformImage?
    let theme: PlaylistTheme
    let heroHeight: CGFloat
    /// A playlist cover the listener designed is drawn from its spec, sharper than its uploaded JPEG.
    var gradientSpec: PlaylistGradientSpec?
    var contentMode: ContentMode = .fit
    /// Replaces the theme color as what the cover dissolves into.
    var meltTargetColor: Color?
    var melt: Melt = .standard

    private var pageColor: Color {
        meltTargetColor ?? (theme.isThemed ? theme.dominantColor : Color(UIColor.systemBackground))
    }

    var body: some View {
        ZStack(alignment: .top) {
            pageColor
            // Drawn before the theme resolves: waiting for it left a blank hero.
            if let coverArtId {
                sharpCover(coverArtId)
                if theme.isThemed || meltTargetColor != nil {
                    meltingEdge(coverArtId)
                }
            }
        }
    }

    @ViewBuilder
    private func sharpCover(_ id: String) -> some View {
        Group {
            if let gradientSpec {
                AnimatedGradientHeroView(spec: gradientSpec)
            } else {
                CoverArtView(id: id, size: Self.coverRequestSize, initialImage: coverImage, contentMode: contentMode)
            }
        }
        .modifier(HeroBand(height: heroHeight))
    }

    private func meltingEdge(_ id: String) -> some View {
        ZStack {
            Group {
                if let gradientSpec {
                    PlaylistGradientView(spec: gradientSpec)
                } else {
                    CoverArtView(id: id, size: Self.coverRequestSize, initialImage: coverImage)
                }
            }
            .modifier(HeroBand(height: heroHeight))
            .blur(radius: melt.blurRadius)
            .drawingGroup()

            fade(from: .clear, to: pageColor, start: melt.colorStart)
                .frame(height: heroHeight)
        }
        .frame(height: heroHeight)
        .mask(fade(from: .clear, to: .black, start: melt.maskStart))
        // Must move exactly like the page background this edge meets.
        .animation(LumaAnimation.theme, value: pageColor)
    }

    private func fade(from top: Color, to bottom: Color, start: CGFloat) -> LinearGradient {
        LinearGradient(stops: [.init(color: top, location: start), .init(color: bottom, location: 1)],
                       startPoint: .top, endPoint: .bottom)
    }

    /// Shared by both layers, so the artwork cache answers the second one.
    private static let coverRequestSize = 600
}

private struct HeroBand: ViewModifier {
    let height: CGFloat

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .clipped()
    }
}
