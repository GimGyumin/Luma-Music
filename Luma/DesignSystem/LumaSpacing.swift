// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import CoreGraphics
import SwiftUI
import UIKit

// MARK: - Spacing scale (4pt grid)

nonisolated enum LumaSpacing {
    static let xs: CGFloat    = 4
    static let s: CGFloat     = 8
    static let m: CGFloat     = 12
    static let l: CGFloat     = 16   // default horizontal screen padding
    static let xl: CGFloat    = 20
    static let xxl: CGFloat   = 24   // between sections
    static let xxxl: CGFloat  = 32
    static let xxxxl: CGFloat = 48

    /// Bottom scroll margin reserved for the iOS tabViewBottomAccessory mini player,
    /// which floats over tab content without extending the safe area.
    static let miniPlayerBottomMargin: CGFloat = 56
}

// MARK: - Corner radius scale

enum LumaCornerRadius {
    static let xs: CGFloat       = 4
    static let s: CGFloat        = 6
    static let standard: CGFloat = 8    // all cover arts, most cards
    static let large: CGFloat     = 12   // full-player cover art, sheets
    static let hero: CGFloat      = 20   // Wrapped stat hero, year card
}

// MARK: - Dashboard geometry

/// Shared geometry for the Home / Discover media shelves.
///
/// 12.9-inch iPad reference: a 320 pt sidebar leaves 1,046 pt of content;
/// after 16 pt side insets, five 184 pt covers and four 24 pt gaps fit almost
/// exactly. A fixed cover size means an 11-inch iPad naturally shows four
/// cards while a 13-inch iPad shows five, without device-specific breakpoints.
enum LumaDashboardLayout {
    static let regularItemSize: CGFloat = 184
    static let regularItemSpacing: CGFloat = 24

    /// True only for the regular-width iPad layout the reference describes.
    /// macOS, iPhone, and compact iPad windows keep their existing geometry.
    static func usesIPadLayout(for sizeClass: UserInterfaceSizeClass?) -> Bool {
        return sizeClass == .regular && UIDevice.current.userInterfaceIdiom == .pad
    }

    /// The regular canvas: a regular-width iPad, or an iPhone scene that is
    /// regular in *both* size classes (the iPhone Duo inner display). A large
    /// iPhone in landscape is regular width but compact height, so it keeps the
    /// phone layouts. Apple's iPhone Duo guidance: decide from the space the
    /// scene offers (size classes), never from a device model or orientation.
    /// The idiom check only preserves the existing iPad behaviour unchanged.
    static func usesRegularCanvas(
        horizontal: UserInterfaceSizeClass?,
        vertical: UserInterfaceSizeClass?
    ) -> Bool {
        guard horizontal == .regular else { return false }
        return UIDevice.current.userInterfaceIdiom == .pad || vertical == .regular
    }

    /// An iPhone scene that is regular in both size classes, which today means
    /// the iPhone Duo inner display. Folding to the outer display makes the
    /// scene compact again and every view falls back to the phone layout.
    static func isExpandedPhoneCanvas(
        horizontal: UserInterfaceSizeClass?,
        vertical: UserInterfaceSizeClass?
    ) -> Bool {
        horizontal == .regular && vertical == .regular
            && UIDevice.current.userInterfaceIdiom == .phone
    }
}

/// Settings proportions shared by the root, subpages, and choice lists.
enum LumaSettingsLayout {
    static let minimumRowHeight: CGFloat = 54
    static let rowInsets = EdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 20)
}

enum LumaAlbumLayout {
    /// Title begins over the darkened bottom of a textured sleeve.
    static let fadedHeadingStart: CGFloat = 1.04
    // Window safe-area headroom belongs to the sleeve, independently of the
    // title baseline. These offsets are proportional to the uncropped square.
    static let fadedWindowArtworkHeadroom: CGFloat = 0.075
    static let fadedWindowHeadingLead: CGFloat = 0.06
    static let fadedTitleLeadIn: CGFloat = 0.30
    static let fadedDetailsTail: CGFloat = 0.14
    /// Extend a narrow strip of the sleeve above its square, keeping the subject
    /// below the floating navigation controls without zooming/cropping the cover.
    static let fadedArtworkTopInset: CGFloat = 0.22
    static let fadedSmoothArtworkTopInset: CGFloat = 0.12
    /// Portrait/photo compositions continue actual pixels through the title area.
    static let photographicArtworkScale: CGFloat = 1.32
    static let photographicHeadroom: CGFloat = 0.14
    /// Keep the original proportions while the native cover continues behind its title.
    static let fadedTallArtworkTitleOverlap: CGFloat = 0.242
    static let fadedTallArtworkHeadroom: CGFloat = 0.10

    /// Keep the sleeve visible through the artist line and finish at the metadata.
    static func fadedTallArtworkFadeRange(
        width: CGFloat, artworkBottom: CGFloat, title: CGRect, details: CGRect?, strongContrast: Bool
    ) -> ClosedRange<CGFloat> {
        let metadataBottom = details?.maxY ?? (title.maxY + width * 0.24)
        let preferredEnd = strongContrast ? title.minY : metadataBottom + width * 0.025
        let end = max(0, min(artworkBottom, preferredEnd))
        let lead = width * (strongContrast ? fadedTitleLeadIn : 0.17)
        let start = max(0, min(title.minY - lead, end - width * 0.19))
        return start...end
    }
    /// Crossfade the original lower edge into the cached edge color; never stretch lettering.
    static let fadedBottomBlend: CGFloat = 0.08
    static func fadedTopInset(for treatment: FadedArtworkTreatment) -> CGFloat {
        switch treatment {
        case .textured: return fadedArtworkTopInset
        case .smooth: return fadedSmoothArtworkTopInset
        case .graphic: return 0
        case .photographic: return photographicHeadroom
        }
    }
    static let fadedTopBlend: CGFloat = 0.04

    /// Height reserved above the title for the sleeve. Square artwork keeps the
    /// original proportions. A native tall preview reserves its real height so
    /// it is never cropped, with a short overlap for the bottom gradient.
    static func fadedHeadingHeightFraction(
        externalArtworkHeightRatio: CGFloat?,
        hasTopInset: Bool,
        treatment: FadedArtworkTreatment
    ) -> CGFloat {
        if let ratio = externalArtworkHeightRatio, ratio.isFinite, ratio > 1 {
            return ratio - fadedTallArtworkTitleOverlap
        }
        return fadedHeadingStart
            - (hasTopInset ? fadedWindowHeadingLead : 0)
            + (!hasTopInset && treatment == .photographic ? photographicHeadroom : 0)
    }
    static let compactControlSide: CGFloat = 52
    static let fadedPlayWidth: CGFloat = 160
    static let coverSideInset: CGFloat = 60
    static let minimumCoverSide: CGFloat = 180
    static let controlSide: CGFloat = 56
    static let insetPlayWidth: CGFloat = 160
    static let wideMinimumInfoWidth: CGFloat = 224
}

// MARK: - Shadow presets

/// Luma shadow values. In dark mode, shadows are invisible against black backgrounds;
/// use `LumaCoverModifier` (via `.lumaCoverStyle()`) which switches to a thin
/// border in dark mode automatically.
// MARK: - Wide / desktop detail layout

/// Shared sizing for macOS + iPad regular detail/player surfaces (not iPhone compact).
enum LumaWideLayout {
    /// Fixed album/playlist sidebar cover on desktop layouts.
    static let heroCoverArtSize: CGFloat = 280
    /// Sidebar column width (cover + horizontal padding).
    static let detailSidebarWidth: CGFloat = 320
    /// Full-player cover cap on iPhone landscape.
    static let playerCoverCapCompactHeight: CGFloat = 240
    /// Wide player: air between the player column and the lyric column, as a
    /// fraction of the window width (Music.app leaves a generous gap).
    static let playerColumnGapFraction: CGFloat = 0.12
    /// Wide player: upper bound for the sleeve so it stays balanced on large Macs.
    static let playerCoverMax: CGFloat = 700
    static let iPadMiniPlayerMaxWidth: CGFloat = 704

    /// macOS always; iPad regular width. iPhone compact stays on the phone Immersive stack.
    static func usesDesktopDetail(horizontalSizeClass: UserInterfaceSizeClass?) -> Bool {
        horizontalSizeClass == .regular
    }

    /// Full player “wide chrome”: desktop detail **or** iPhone landscape (compact height).
    static func usesWidePlayerLayout(
        horizontalSizeClass: UserInterfaceSizeClass?,
        verticalSizeClass: UserInterfaceSizeClass?
    ) -> Bool {
        horizontalSizeClass == .regular || verticalSizeClass == .compact
    }
}

// MARK: - View modifier: content width

/// How aggressively content is centered on wide layouts (macOS windows, iPad regular width).
enum LumaContentWidthStyle {
    /// Browse / home / discover — nearly fill the detail column.
    case fill
    /// Settings / dense text — keep a readable column.
    case readable
}

struct ContentWidthModifier: ViewModifier {
    var style: LumaContentWidthStyle = .fill

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    /// Readable column: keeps dense text (settings, long lists) from stretching across a large window
    /// or a full-width iPad canvas. `.fill` is left alone — shelves and grids want the width.
    private func readableWidth(_ total: CGFloat) -> CGFloat {
        let inset: CGFloat = 48
        switch total {
        case ..<900:  return min(total - inset, 640)
        case ..<1200: return min(total - inset, 780)
        case ..<1600: return min(total - inset, 920)
        default:      return min(total - inset, 1080)
        }
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if horizontalSizeClass == .regular, style == .readable {
            // iPad at full width (or the wide half of Split View) gets the same readable cap as macOS;
            // iPhone stays edge-to-edge because it never has a regular horizontal size class.
            content
                .containerRelativeFrame(.horizontal, alignment: .center) { total, _ in
                    readableWidth(total)
                }
        } else {
            content
        }
    }
}

extension View {
    /// Fade transparent scrolling content into its existing backdrop. Apply before
    /// button overlays and outside the scroll content, so only viewport edges fade.
    /// Opaque page backgrounds should use the native soft scroll-edge helpers below.
    func lumaContentEdgeFade(top: CGFloat = 0, bottom: CGFloat = 0) -> some View {
        mask {
            GeometryReader { geometry in
                let height = max(0, geometry.size.height)
                let ramp = Gradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black.opacity(0.15625), location: 0.25),
                    .init(color: .black.opacity(0.5), location: 0.5),
                    .init(color: .black.opacity(0.84375), location: 0.75),
                    .init(color: .black, location: 1)
                ])
                VStack(spacing: 0) {
                    LinearGradient(gradient: ramp, startPoint: .top, endPoint: .bottom)
                        .frame(height: min(max(0, top), height * 0.25))
                    Rectangle().fill(.black)
                    LinearGradient(gradient: ramp, startPoint: .bottom, endPoint: .top)
                        .frame(height: min(max(0, bottom), height * 0.30))
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    func lumaContentWidth(_ style: LumaContentWidthStyle = .fill) -> some View {
        modifier(ContentWidthModifier(style: style))
    }

    /// Album artwork can remain unobscured until content scrolls under the bar.
    /// Let the system blend content into fixed navigation chrome.
    @ViewBuilder
    func lumaSoftTopScrollEdge(isVisible: Bool = true) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            self
                .scrollEdgeEffectHidden(!isVisible, for: .top)
                .scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            self
        }
    }

    /// Native bars own the backdrop and blend scrolling content into their material.
    /// Avoid a black overlay here: it ends at the viewport and leaves a visible seam.
    /// `isHidden` is for pages that paint their own tone through the reserved player
    /// strip: the system wash is tinted with the page background, so it would cover
    /// that tone with a lighter band instead of blending into it.
    @ViewBuilder
    func lumaSoftBottomScrollEdge(isHidden: Bool = false) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            self
                .scrollEdgeEffectHidden(isHidden, for: .bottom)
                .scrollEdgeEffectStyle(.soft, for: .bottom)
        } else {
            self
        }
    }

    /// Hides top + bottom scroll-edge blur (lyrics above chrome / translate controls).
    /// Do not set `.hard` first — that still paints a visible bottom band under lyrics.
    @ViewBuilder
    func lumaHideScrollEdgeEffects() -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            self
                .scrollEdgeEffectHidden(true, for: .top)
                .scrollEdgeEffectHidden(true, for: .bottom)
        } else {
            self
        }
    }
}

// MARK: - View modifier: cover art style

struct LumaCoverModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        content
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            .shadow(
                color: colorScheme == .dark ? .clear : .black.opacity(0.1),
                radius: 2,
                y: 1
            )
            .overlay {
                if colorScheme == .dark {
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .stroke(Color.lumaCoverBorder, lineWidth: 1)
                }
            }
    }
}

extension View {
    /// Clips to a rounded rectangle, adds shadow in light mode and a thin border in dark mode.
    func lumaCoverStyle(cornerRadius: CGFloat = LumaCornerRadius.standard) -> some View {
        modifier(LumaCoverModifier(cornerRadius: cornerRadius))
    }
}
