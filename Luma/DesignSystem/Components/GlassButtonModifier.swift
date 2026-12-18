// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

private enum LumaGlassStyle {
    /// Adaptive frosted tint that stays visible in dark mode (near-black chrome) and light mode.
    /// Uses `.primary` so it inverts with the color scheme — white frost on dark, dark frost on light.
    static var defaultTint: Color { Color.primary.opacity(0.20) }
}

extension View {
    /// Circular control (HIG-sized tap target). Uses Liquid Glass only when
    /// `LumaPerformance.preferCheapChrome` is false — otherwise a flat fill so
    /// compositor work cannot starve AudioStreaming.
    @ViewBuilder
    func lumaGlassButton(size: CGFloat = 44, tint: Color? = nil, interactive: Bool = false) -> some View {
        let resolved = tint ?? LumaGlassStyle.defaultTint
        let usesExplicitTint = tint != nil
        if !LumaPerformance.preferCheapChrome,
           #available(macOS 26.0, iOS 26.0, *) {
            let glass: Glass = usesExplicitTint ? .clear.tint(resolved) : .regular
            self
                .frame(width: size, height: size)
                .contentShape(Circle())
                .glassEffect(interactive ? glass.interactive() : glass, in: .circle)
        } else {
            self
                .frame(width: size, height: size)
                .contentShape(Circle())
                .background {
                    Circle()
                        .fill(resolved)
                        .overlay(Circle().strokeBorder(.primary.opacity(0.18), lineWidth: 0.5))
                }
        }
    }

    /// Capsule control. Same cheap-chrome gate as `lumaGlassButton`.
    @ViewBuilder
    func lumaGlassCapsule() -> some View {
        if !LumaPerformance.preferCheapChrome, #available(iOS 26.0, *) {
            self
                .contentShape(Capsule())
                .glassEffect(.regular, in: .capsule)
        } else {
            self.background {
                Capsule()
                    .fill(LumaGlassStyle.defaultTint)
                    .overlay(Capsule().strokeBorder(.primary.opacity(0.18), lineWidth: 0.5))
            }
        }
    }
}

extension View {
    /// Native glass action for content-level Play / Shuffle / Retry controls.
    /// Prefer this over drawing a glass capsule inside the button label: the
    /// system style supplies the pressed state, focus ring and hit target.
    @ViewBuilder
    func lumaGlassAction(prominent: Bool = false) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            if prominent {
                self.buttonStyle(.glassProminent)
                    .tint(.lumaAccent)
                    .foregroundStyle(.white)
            } else {
                self.buttonStyle(.glass)
            }
        } else if prominent {
            self.buttonStyle(.borderedProminent)
                .tint(.lumaAccent)
                .foregroundStyle(.white)
        } else {
            self.buttonStyle(.bordered)
                .tint(.secondary)
                .foregroundStyle(.primary)
        }
    }

    /// Over-cover HERO round button: transparent tap area + soft shadow for glyph legibility.
    func lumaHeroButton(size: CGFloat = 44) -> some View {
        self
            .shadow(color: .black.opacity(0.28), radius: 3, y: 1)
            .frame(width: size, height: size)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Circle())
    }

    /// Glyph for a standard toolbar item that floats over artwork.
    ///
    /// iOS 26+: returns the label untouched. The toolbar's Liquid Glass owns the
    /// background, ink (from `toolbarColorScheme`), size, pressed state and
    /// hit target, so adding a frame, shadow or foreground here would stack a
    /// second treatment on top of the system one.
    ///
    /// iOS 18.6: there is no toolbar glass, so the legacy shadowed glyph keeps
    /// the control legible over bright or dark covers.
    @ViewBuilder
    func lumaArtworkToolbarGlyph(ink: Color, size: CGFloat = 44, pointSize: CGFloat = 20,
                                 weight: Font.Weight = .semibold) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            self
        } else {
            self
                .font(.system(size: pointSize, weight: weight))
                .foregroundStyle(ink)
                .lumaHeroButton(size: size)
        }
    }

    /// `.plain` button style only where the legacy artwork glyph is drawn.
    /// On iOS 26 the toolbar keeps its automatic style and glass.
    @ViewBuilder
    func lumaLegacyArtworkToolbarButtonStyle() -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            self
        } else {
            self.buttonStyle(.plain)
        }
    }

    /// Capsule control without Liquid Glass (queue shuffle / repeat / auto-extend pills).
    func lumaPlainCapsule(fill: Color) -> some View {
        self
            .contentShape(Capsule())
            .background {
                Capsule()
                    .fill(fill)
            }
    }
}
