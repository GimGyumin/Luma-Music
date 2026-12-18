// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// The previous/next double triangle. Each tap moves the triangles one place in
/// the skip direction: the leading one shrinks away and a new one grows behind.
struct SkipGlyph: View {
    let goesBack: Bool
    /// Taps so far; each change plays the movement once.
    let taps: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Keeps the system symbol's size and baseline for layout.
        Image(systemName: "forward.fill")
            .hidden()
            .overlay {
                GeometryReader { proxy in
                    let step = proxy.size.width / 2
                    KeyframeAnimator(initialValue: CGFloat.zero, trigger: reduceMotion ? 0 : taps) { progress in
                        ZStack {
                            triangle(step: step)
                                .scaleEffect(progress, anchor: Self.leadingCentre)
                                .opacity(progress)
                            triangle(step: step)
                                .offset(x: step * progress)
                            triangle(step: step)
                                .scaleEffect(1 - progress, anchor: Self.leadingCentre)
                                .opacity(1 - progress)
                                .offset(x: step)
                        }
                    } keyframes: { _ in
                        MoveKeyframe(0)
                        CubicKeyframe(1, duration: 0.32)
                    }
                }
            }
            .scaleEffect(x: goesBack ? -1 : 1)
    }

    /// Centre of the left half, where one triangle sits inside the full symbol.
    private static let leadingCentre = UnitPoint(x: 0.25, y: 0.5)

    /// One triangle: the left half of the symbol, so it matches the system shape.
    private func triangle(step: CGFloat) -> some View {
        Image(systemName: "forward.fill")
            .mask(alignment: .leading) { Rectangle().frame(width: step) }
    }
}

/// Now Playing transport press: a soft disc behind the glyph and a slight push in.
struct PlayerTransportButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                Circle()
                    .fill(.white.opacity(configuration.isPressed ? 0.14 : 0))
                    .scaleEffect(configuration.isPressed || reduceMotion ? 1 : 0.7)
            }
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.9 : 1)
            .animation(.easeOut(duration: configuration.isPressed ? 0.1 : 0.3), value: configuration.isPressed)
    }
}
