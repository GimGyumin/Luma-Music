// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Full-viewport proportions measured from the supplied Music player reference.
/// Geometry comes from the presenting window, including its actual safe areas.
nonisolated struct ImmersivePlayerMetrics {
    let size: CGSize
    let topInset: CGFloat
    var bottomInset: CGFloat = 0
    var brightArtwork = false
    var immersiveArtworkTop: CGFloat { brightArtwork ? LumaSpacing.l : 0 }
    var immersiveArtworkTopBlend: CGFloat { brightArtwork ? LumaSpacing.s : 0 }
    var infoTop: CGFloat { min(size.height * 0.5465, scrubberTop - 56) }
    var scrubberTop: CGFloat { min(size.height * 0.632, transportCenter - 92) }
    var transportCenter: CGFloat { min(size.height * 0.7465, volumeCenter - 70) }
    var volumeCenter: CGFloat { min(size.height * 0.852, footerCenter - 46) }
    var footerCenter: CGFloat { min(size.height * 0.9105, size.height - bottomInset - 32) }
    var contentWidth: CGFloat { max(0, size.width - 2 * LumaSpacing.xxxl) }
    var infoWidth: CGFloat { max(0, size.width - LumaSpacing.xxxl - 26) }
    var footerWidth: CGFloat { max(0, size.width - 2 * Self.footerInset) }
    /// Reference artwork is square, with the same side insets as the seek bar.
    /// Keep the cover above the title on short phones; never center it in the lyrics slot.
    var standardArtworkFrame: CGRect {
        let top = max(topInset + Self.panelTopGap, size.height * 0.109)
        let side = max(0, min(size.width - 2 * Self.standardArtworkHorizontalInset,
                              infoTop - LumaSpacing.xl - top))
        return CGRect(x: (size.width - side) / 2, y: top, width: side, height: side)
    }

    static func panelLift(for surface: PlayerSurface) -> CGFloat {
        switch surface {
        case .player: 0
        case .queue: panelHeaderLift
        case .lyrics: lyricsPanelHeaderLift
        }
    }

    /// Unclipped artwork slot in full-viewport coordinates, shared by both
    /// the traveling image and the real header/gesture targets.
    func coverFrame(for surface: PlayerSurface, immersive: Bool, playing: Bool,
                    artworkHeightRatio: CGFloat = 1) -> CGRect {
        guard surface == .player else {
            return CGRect(x: LumaSpacing.xxxl, y: topInset + Self.panelTopGap - Self.panelLift(for: surface),
                          width: Self.panelHeaderSide, height: Self.panelHeaderSide)
        }
        if immersive {
            return CGRect(x: 0, y: immersiveArtworkTop, width: size.width, height: size.width * artworkHeightRatio)
        }
        let frame = standardArtworkFrame
        let inset = playing ? 0 : frame.width * (1 - PlayerArtworkPlaybackModifier.pausedScale) / 2
        return frame.insetBy(dx: inset, dy: inset)
    }
    static let standardArtworkHorizontalInset: CGFloat = 32
    static let standardArtworkCornerRadius: CGFloat = 10
    static let footerInset: CGFloat = 30
    static let portraitHandleTopPadding: CGFloat = 3
    static let gripWidth: CGFloat = 60
    /// Glyph sizes sampled from Music on iOS 26 at 402 pt width.
    static let favoriteGlyph: CGFloat = 22
    static let menuGlyph: CGFloat = 22
    static let transportSkipGlyph: CGFloat = 28
    static let transportPlayGlyph: CGFloat = 46
    static let blendStart: CGFloat = 0.72
    /// Height of the bottom strip sampled from the sleeve for the Release player backdrop.
    static let edgeBand: CGFloat = 0.04
    static let footerHeight: CGFloat = 54
    static let footerGlyph: CGFloat = 20
    static let footerSelectionDiameter: CGFloat = 38
    static let flowingFooterReservation: CGFloat = 66
    static let panelTopGap: CGFloat = 34
    /// Raises the lyrics/queue panel a few points so its header sits closer to
    /// the top chrome without changing the player or footer geometry.
    static let panelHeaderLift: CGFloat = 6
    /// Lyrics uses the queue's header position. A separate 15 pt lift put the
    /// cover, title and artist 9 pt higher on lyrics than on the queue, so the
    /// header jumped when switching between the two panels.
    static let lyricsPanelHeaderLift: CGFloat = panelHeaderLift
    static let panelHeaderSide: CGFloat = 72
    static let lyricsTranslationDiameter: CGFloat = 38
    static let lyricsTranslationTapSize: CGFloat = 44
    static let dismissTapWidth: CGFloat = 160
    static let dismissTapHeight: CGFloat = 44
    static let landscapeTranslationGap: CGFloat = 12
}

/// Five stable slots: track info, seek controls, transport, volume, output toolbar.
/// Keeping their coordinates independent prevents title/quality changes moving rows.
struct ImmersivePlayerControlsLayout: Layout {
    var topInset: CGFloat = 0
    var bottomInset: CGFloat = 0
    var expandedPanel = false
    var showsStandardArtwork = false
    var panelBottomSpacing: CGFloat = LumaSpacing.l
    /// Lifts only the lyrics/queue panel; the player and footer stay put.
    var panelTopLift: CGFloat = 0
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let metrics = ImmersivePlayerMetrics(size: bounds.size, topInset: topInset, bottomInset: bottomInset)
        let artwork = metrics.standardArtworkFrame
        let panelTop = (showsStandardArtwork ? artwork.minY : topInset + ImmersivePlayerMetrics.panelTopGap)
            - panelTopLift
        let panelBottom = showsStandardArtwork ? artwork.maxY
            : (expandedPanel ? bounds.height
                : metrics.scrubberTop - panelBottomSpacing)
        let slots: [(CGFloat, CGFloat, CGFloat, UnitPoint)] = [
            (metrics.infoTop, metrics.infoWidth, 48, .top),
            (metrics.scrubberTop, metrics.contentWidth, 40, .top),
            (metrics.transportCenter, bounds.width * 0.73, 88, .center),
            (metrics.volumeCenter, metrics.contentWidth, 36, .center),
            (metrics.footerCenter, metrics.footerWidth, ImmersivePlayerMetrics.footerHeight, .center),
            (panelTop, bounds.width, max(0, panelBottom - panelTop), .top)
        ]
        for (index, subview) in subviews.enumerated() where index < slots.count {
            let (y, width, height, anchor) = slots[index]
            let x = index == 0 ? bounds.minX + LumaSpacing.xxxl + width / 2 : bounds.midX
            subview.place(at: CGPoint(x: x, y: bounds.minY + y), anchor: anchor,
                          proposal: ProposedViewSize(width: width, height: height))
        }
    }
}

enum ImmersivePlayerInk {
    static let primary = Color.white
    static let artist = Color.white.opacity(0.70)
    static let timing = Color.white.opacity(0.62)
    static let quality = Color.white.opacity(0.72)
    static let controls = Color.white.opacity(0.88)
}

/// Control ink for the player. Rails, fills and glyphs are **added** to whatever
/// is behind them (`plusLighter`), as measured in Music's player, and the ink
/// carries a little of the artwork's hue so colour shows on muted pages too. A
/// black, white or gray cover keeps white ink. Title and transport stay white
/// (docs/PLAYER_CONTROL_COLOR.md).
///
/// On a light page (dark ink) the same tokens are black with normal blending.
struct ImmersiveSliderPalette: Equatable {
    let normalFill: Color
    let volumeFill: Color
    let pressedFill: Color
    let track: Color
    let pressedTrack: Color
    let volumeTrack: Color
    let normalTime: Color
    let pressedTime: Color
    let icon: Color
    /// The current audio route is the one active control in Music's footer, so
    /// its glyph sits a step brighter than the lyrics and queue glyphs.
    let routeIcon: Color
    /// Text outside the blended controls, so it uses ordinary blending.
    /// Music colours the artist name more strongly than the controls.
    let artist: Color
    /// The filled disc or capsule of a control that is on; its glyph is cut out.
    let activeControlFill: Color
    /// Applies to the views that draw the tokens above, except `artist`.
    let blendMode: BlendMode

    /// - Parameters:
    ///   - background: the page behind the controls; sets contrast.
    ///   - tint: the artwork-derived colour whose hue the ink takes. One value for
    ///     Now Playing, lyrics and queue keeps them alike. Defaults to `background`.
    static func make(background: Color, tint: Color? = nil, usesDarkInk: Bool = false) -> ImmersiveSliderPalette {
        let ink = PlayerSemanticInk(background: background, tint: tint ?? background, usesDarkInk: usesDarkInk)
        // The base strengths are read from screenshots of Music's player. Under
        // `plusLighter` a fill adds to the rail beneath it, so the fill carries
        // only what is left of its strength.
        return ImmersiveSliderPalette(
            normalFill: ink.fill(0.50, over: 0.14, minimumContrast: 3, ceiling: 0.64),
            volumeFill: ink.fill(0.60, over: 0.13, minimumContrast: 3, ceiling: 0.68),
            pressedFill: ink.primary,
            track: ink.added(0.14, minimumContrast: 1.3, ceiling: 0.28),
            pressedTrack: ink.added(0.24, minimumContrast: 1.45, ceiling: 0.36),
            volumeTrack: ink.added(0.13, minimumContrast: 1.3, ceiling: 0.28),
            normalTime: ink.added(0.34, minimumContrast: 3, ceiling: 0.52),
            pressedTime: ink.primary.opacity(0.96),
            icon: ink.added(0.50, minimumContrast: 3, ceiling: 0.60),
            routeIcon: ink.added(0.56, minimumContrast: 4.5, ceiling: 0.66),
            artist: ink.secondaryText(),
            activeControlFill: ink.added(0.44, minimumContrast: 3, ceiling: 0.56),
            blendMode: usesDarkInk ? .normal : .plusLighter
        )
    }
}

/// The ink (near white with the artwork's hue; black on a light page) at the
/// smallest opacity, from a starting value, that meets a WCAG contrast target.
nonisolated struct PlayerSemanticInk {
    let usesDarkInk: Bool
    private let page: (Double, Double, Double)
    private let pageLuminance: Double
    /// How much colour the page itself already gives the added ink.
    private let pageChroma: Double
    /// OKLCH chroma and hue of the artwork colour; zero chroma for a neutral one.
    private let chroma: Double
    private let hue: Double

    /// The background engine keeps the field behind the controls at or below
    /// this. A paler page colour (from a white cover) must not push the added
    /// ink up until every control is pure white.
    static let brightestControlField = 0.40
    /// Below this OKLCH chroma a cover is treated as gray, so noise in a black or
    /// white cover does not tint the controls.
    static let neutralChroma = 0.025

    init(background: Color, tint: Color, usesDarkInk: Bool) {
        self.usesDarkInk = usesDarkInk
        var page = ArtworkColorMath.srgb(background) ?? (0.12, 0.12, 0.12)
        let brightness = 0.2126 * page.0 + 0.7152 * page.1 + 0.0722 * page.2
        if !usesDarkInk, brightness > Self.brightestControlField {
            let scale = Self.brightestControlField / brightness
            page = (page.0 * scale, page.1 * scale, page.2 * scale)
        }
        self.page = page
        pageLuminance = ArtworkColorMath.relativeLuminance(page.0, page.1, page.2)
        let pageLab = ArtworkColorMath.oklab(page.0, page.1, page.2)
        pageChroma = hypot(pageLab.a, pageLab.b)
        let source = ArtworkColorMath.srgb(tint) ?? page
        let lab = ArtworkColorMath.oklab(source.0, source.1, source.2)
        let measured = hypot(lab.a, lab.b)
        chroma = measured < Self.neutralChroma ? 0 : measured
        hue = atan2(lab.b, lab.a)
    }

    var primary: Color {
        guard !usesDarkInk else { return .black }
        guard chroma > 0 else { return .white }
        // Music adds close to neutral white over a coloured page (the page supplies
        // the colour). The tint fades in only as the page turns muted, so a colourful
        // cover still reads in colour there.
        let muted = min(1, max(0, (0.08 - pageChroma) / 0.06))
        guard muted > 0 else { return .white }
        return ArtworkColorMath.color(lightness: 0.93, chroma: min(0.04, chroma * 0.55) * muted, hue: hue)
    }

    /// The artist name: a lighter, stronger shade of the artwork's hue that keeps
    /// 4.5 : 1 on the page; white at 70 % or more for a gray cover.
    func secondaryText() -> Color {
        guard !usesDarkInk, chroma > 0 else { return neutral(0.70, minimumContrast: 4.5, ceiling: 0.88) }
        var lightness = 0.76
        while lightness < 0.95 {
            let candidate = ArtworkColorMath.color(lightness: lightness, chroma: min(0.095, chroma * 1.1), hue: hue)
            if let rgb = ArtworkColorMath.srgb(candidate),
               ArtworkColorMath.contrastRatio(ArtworkColorMath.relativeLuminance(rgb.0, rgb.1, rgb.2),
                                              pageLuminance) >= 4.5 {
                return candidate
            }
            lightness += 0.02
        }
        return neutral(0.80, minimumContrast: 4.5, ceiling: 0.92)
    }

    /// For ordinary (source-over) blending.
    func neutral(_ opacity: Double, minimumContrast: Double, ceiling: Double) -> Color {
        return raised(opacity, minimumContrast: minimumContrast, ceiling: ceiling) { channel, ink, alpha in
            channel + (ink - channel) * alpha
        }
    }

    /// For `plusLighter`, which adds the ink to the page. Dark ink blends normally.
    func added(_ opacity: Double, minimumContrast: Double, ceiling: Double) -> Color {
        guard !usesDarkInk else {
            return neutral(min(0.9, opacity + 0.2), minimumContrast: minimumContrast, ceiling: 0.92)
        }
        return raised(opacity, minimumContrast: minimumContrast, ceiling: ceiling) { channel, ink, alpha in
            min(1, channel + ink * alpha)
        }
    }

    /// A slider's filled part, given the rail it is drawn over.
    func fill(_ total: Double, over rail: Double, minimumContrast: Double, ceiling: Double) -> Color {
        let whole = added(total, minimumContrast: minimumContrast, ceiling: ceiling)
        guard !usesDarkInk else { return whole }
        let alpha = Double(whole.resolve(in: EnvironmentValues()).opacity)
        return primary.opacity(max(0, alpha - rail))
    }

    private func raised(_ opacity: Double, minimumContrast: Double, ceiling: Double,
                        composite: (Double, Double, Double) -> Double) -> Color {
        let ink = ArtworkColorMath.srgb(primary) ?? (1, 1, 1)
        var alpha = opacity
        while alpha < ceiling {
            let luminance = ArtworkColorMath.relativeLuminance(
                composite(page.0, ink.0, alpha), composite(page.1, ink.1, alpha), composite(page.2, ink.2, alpha))
            if ArtworkColorMath.contrastRatio(luminance, pageLuminance) >= minimumContrast { break }
            alpha += 0.02
        }
        return primary.opacity(min(alpha, ceiling))
    }
}

/// A surface-independent footer in window coordinates. Safe-area insets are
/// measured by the caller; lyrics/queue content never participates in placement.
struct PortraitPlayerFooterLayout: Layout {
    var topInset: CGFloat = 0
    var bottomInset: CGFloat = 0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let fullSize = CGSize(width: bounds.width, height: bounds.height + topInset + bottomInset)
        let metrics = ImmersivePlayerMetrics(size: fullSize, topInset: topInset, bottomInset: bottomInset)
        for subview in subviews {
            subview.place(at: CGPoint(x: bounds.midX, y: bounds.minY + metrics.footerCenter - topInset),
                          anchor: .center, proposal: ProposedViewSize(
                            width: metrics.footerWidth,
                            height: ImmersivePlayerMetrics.footerHeight))
        }
    }
}

/// Identical geometry on every player surface; no shadow or stretched capsule.
struct PlayerDismissHandle: View {
    let contentColor: Color
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Capsule()
                .fill(contentColor.opacity(0.65))
                .frame(width: ImmersivePlayerMetrics.gripWidth, height: LumaSpacing.xs)
                .frame(width: ImmersivePlayerMetrics.dismissTapWidth,
                       height: ImmersivePlayerMetrics.dismissTapHeight, alignment: .top)
                .padding(.top, LumaSpacing.xs)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Close player", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
    }
}

/// Keep artwork layout stable while transport state animates its visual bounds.
struct PlayerArtworkPlaybackModifier: ViewModifier {
    let isPlaying: Bool
    let reduceMotion: Bool
    /// The standard portrait card sits directly above the track title. Its
    /// bottom shadow edge was visible as a faint horizontal line across that gap;
    /// the artwork border already provides enough separation.
    var showsShadow: Bool = true
    // 378px / 518px in the supplied paused/playing references.
    nonisolated static let pausedScale: CGFloat = 0.73

    func body(content: Content) -> some View {
        content
            .shadow(color: showsShadow ? .black.opacity(isPlaying ? 0.32 : 0.16) : .clear,
                    radius: isPlaying ? 24 : 12, y: isPlaying ? 12 : 6)
            .scaleEffect(isPlaying ? 1 : Self.pausedScale)
            .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.86), value: isPlaying)
    }
}

/// Uses the exact square-height slot proposed by the portrait layout. Visual scale
/// never changes the slot or moves the track info, scrubber, or transport controls.
struct StandardPlayerArtworkSlot<Artwork: View>: View {
    let isPlaying: Bool
    let reduceMotion: Bool
    @ViewBuilder var artwork: (CGFloat) -> Artwork

    var body: some View {
        GeometryReader { geometry in
            let side = max(0, min(geometry.size.width - 2 * ImmersivePlayerMetrics.standardArtworkHorizontalInset,
                                  geometry.size.height))
            artwork(side)
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: ImmersivePlayerMetrics.standardArtworkCornerRadius,
                                            style: .continuous))
                .modifier(PlayerArtworkPlaybackModifier(
                    isPlaying: isPlaying,
                    reduceMotion: reduceMotion,
                    showsShadow: false
                ))
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
        }
    }
}
