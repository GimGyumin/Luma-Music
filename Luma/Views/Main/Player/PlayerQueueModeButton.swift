// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// Queue modes share a 44-point tap target while their portrait capsules follow
/// the smaller visual proportions of the system player.
struct PlayerQueueModeButton: View {
    enum Glyph: Equatable {
        case system(String)
        /// Luma's own drawings: SF Symbols has no AutoMix or Crossfade symbol.
        case autoMix
        case crossfade
    }

    let glyph: Glyph
    let isActive: Bool
    let label: LocalizedStringKey
    let compact: Bool
    let contentColor: Color
    let secondaryContentColor: Color
    /// The artwork-tinted colours shared with the player's sliders and buttons.
    var palette: ImmersiveSliderPalette? = nil
    let action: () -> Void
    @ScaledMetric(relativeTo: .body) private var portraitGlyph: CGFloat = 20
    @ScaledMetric(relativeTo: .body) private var portraitHeight: CGFloat = 38
    @ScaledMetric(relativeTo: .body) private var drawnGlyphHeight: CGFloat = 16

    init(glyph: Glyph, isActive: Bool, label: LocalizedStringKey, compact: Bool, contentColor: Color,
         secondaryContentColor: Color, palette: ImmersiveSliderPalette? = nil, action: @escaping () -> Void) {
        self.palette = palette
        self.glyph = glyph
        self.isActive = isActive
        self.label = label
        self.compact = compact
        self.contentColor = contentColor
        self.secondaryContentColor = secondaryContentColor
        self.action = action
    }

    init(systemImage: String, isActive: Bool, label: LocalizedStringKey, compact: Bool, contentColor: Color,
         secondaryContentColor: Color, palette: ImmersiveSliderPalette? = nil, action: @escaping () -> Void) {
        self.init(glyph: .system(systemImage), isActive: isActive, label: label, compact: compact,
                  contentColor: contentColor, secondaryContentColor: secondaryContentColor, palette: palette,
                  action: action)
    }

    /// An active mode's glyph is cut out of its capsule and shows the background.
    private var cutsOutGlyph: Bool { palette != nil && isActive }

    private var ink: Color {
        if let palette { return isActive ? .black : palette.icon }
        return compact ? (isActive ? .black.opacity(0.72) : .white.opacity(0.94))
            : (isActive ? .white : secondaryContentColor)
    }
    private var fill: Color {
        if let palette { return isActive ? palette.activeControlFill : palette.track }
        return compact ? .white.opacity(isActive ? 0.60 : 0.12)
            : (isActive ? LumaColors.accent.opacity(0.70) : contentColor.opacity(0.14))
    }
    var body: some View {
        Button {
            HapticFeedback.light.trigger()
            action()
        } label: {
            Group {
                switch glyph {
                case .system(let name):
                    Image(systemName: name)
                        .font(.system(size: compact ? portraitGlyph : 17, weight: .semibold))
                case .autoMix:
                    AutoMixGlyph()
                        .frame(width: drawnGlyphHeight * 1.6, height: drawnGlyphHeight)
                case .crossfade:
                    CrossfadeGlyph()
                        .frame(width: drawnGlyphHeight * 1.5, height: drawnGlyphHeight)
                }
            }
            .foregroundStyle(ink)
            .blendMode(cutsOutGlyph ? .destinationOut : .normal)
            .frame(maxWidth: .infinity)
            .frame(height: compact ? portraitHeight : 48)
            .lumaPlainCapsule(fill: fill)
            .compositingGroup()
            .blendMode(palette?.blendMode ?? .normal)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

/// Two overlapping discs: the outgoing song fading, the incoming one arriving.
private struct AutoMixGlyph: View {
    var body: some View {
        GeometryReader { geometry in
            let side = geometry.size.height
            let line = max(1.5, side / 8)
            ZStack {
                Circle()
                    .strokeBorder(lineWidth: line)
                    .opacity(0.45)
                    .frame(width: side, height: side)
                    .position(x: side / 2, y: side / 2)
                Circle()
                    .strokeBorder(lineWidth: line)
                    .overlay(Circle().padding(side * 0.3))
                    .frame(width: side, height: side)
                    .position(x: geometry.size.width - side / 2, y: side / 2)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Two curves crossing: one song fading out while the other fades in.
private struct CrossfadeGlyph: View {
    var body: some View {
        GeometryReader { geometry in
            let w = geometry.size.width, h = geometry.size.height
            let line = max(1.5, h / 8)
            let style = StrokeStyle(lineWidth: line, lineCap: .round)
            ZStack {
                Path { path in
                    path.move(to: CGPoint(x: line, y: h - line))
                    path.addCurve(to: CGPoint(x: w - line, y: line),
                                  control1: CGPoint(x: w * 0.55, y: h - line), control2: CGPoint(x: w * 0.45, y: line))
                }
                .stroke(style: style)
                Path { path in
                    path.move(to: CGPoint(x: line, y: line))
                    path.addCurve(to: CGPoint(x: w - line, y: h - line),
                                  control1: CGPoint(x: w * 0.55, y: line), control2: CGPoint(x: w * 0.45, y: h - line))
                }
                .stroke(style: style)
                .opacity(0.45)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The queue's blend button while Hi-Res Lossless rules out AutoMix and Crossfade.
enum QueueBlendUnavailable: String, Identifiable {
    case autoMix
    case crossfade

    var id: String { rawValue }

    var title: String {
        switch self {
        case .autoMix: String(localized: "AutoMix Unavailable", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case .crossfade: String(localized: "Crossfade Unavailable", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        }
    }

    var message: String {
        switch self {
        case .autoMix:
            String(localized: "To use AutoMix, change Audio Quality from Hi-Res Lossless.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case .crossfade:
            String(localized: "To use Crossfade, change Audio Quality from Hi-Res Lossless.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        }
    }
}

extension View {
    func queueBlendUnavailableAlert(_ item: Binding<QueueBlendUnavailable?>) -> some View {
        alert(item.wrappedValue?.title ?? "", isPresented: Binding(
            get: { item.wrappedValue != nil },
            set: { if !$0 { item.wrappedValue = nil } }
        ), presenting: item.wrappedValue) { _ in
            Button(String(localized: "OK", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)) {}
        } message: { reason in
            Text(reason.message)
        }
    }
}
