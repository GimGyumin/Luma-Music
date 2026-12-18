// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// A 3×3 mesh gradient built from a three-colour palette, used as a full-bleed background. Where
/// `MeshGradient` is unavailable it draws a diagonal linear gradient instead. The optional breathing motion
/// stops while the view is off screen or covered, outside the active scene, and whenever
/// `PerformanceGovernor` withdraws decorative motion (Low Power Mode, Reduce Motion, thermal pressure).
struct MeshGradientBackground: View {
    /// 3 colors from WrappedYearPalette.
    let palette: [Color]
    /// When true, subtly animates mesh control points (8s period, ±0.04 amplitude).
    let animated: Bool

    @Environment(\.scenePhase) private var scenePhase
    /// False while the full player (or another full cover) hides this tab;
    /// a cover does not send `onDisappear` to the views underneath it.
    @Environment(\.playbackVisualsPresented) private var surfacePresented
    /// Observed so a budget change restarts/stops the animation immediately instead of waiting for
    /// the next unrelated state change.
    @State private var governor = PerformanceGovernor.shared
    @State private var isVisible = false

    /// Which palette entry fills each mesh node, row by row: a diagonal sweep from the first colour in the
    /// top-leading corner, through the second across the middle, to the third in the bottom-trailing corner.
    private static let paletteLayout = [0, 0, 1,
                                        0, 1, 1,
                                        1, 2, 2]

    private var shouldAnimate: Bool {
        guard animated, isVisible, scenePhase == .active else { return false }
        return governor.budget.allowsDecorativeMotion && surfacePresented
    }

    var body: some View {
        Group {
            if shouldAnimate {
                TimelineView(.animation(minimumInterval: governor.budget.meshFrameInterval)) { context in
                    meshLayer(phase: Self.breathingPhase(at: context.date))
                }
            } else {
                meshLayer(phase: 0)
            }
        }
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
    }

    /// Eases from 0 to 1 and back over a 16-second cycle (half a cosine wave every 8 seconds).
    private static func breathingPhase(at date: Date) -> Float {
        let angle = date.timeIntervalSinceReferenceDate * .pi / 8
        return Float((1 - cos(angle)) / 2)
    }

    @ViewBuilder
    private func meshLayer(phase: Float) -> some View {
        if #available(iOS 18, macOS 15, *) {
            MeshGradient(width: 3, height: 3, points: controlPoints(phase), colors: nodeColors)
        } else {
            LinearGradient(colors: palette, startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    /// The corners stay pinned; the edge midpoints and the centre lean a few percent as `phase` grows.
    private func controlPoints(_ phase: Float) -> [SIMD2<Float>] {
        let nudge = 0.03 * phase
        let lean = 0.04 * phase
        let top: [SIMD2<Float>] = [SIMD2<Float>(0, 0), SIMD2<Float>(0.5 + lean, 0), SIMD2<Float>(1, 0)]
        let middle: [SIMD2<Float>] = [SIMD2<Float>(0, 0.5 + nudge), SIMD2<Float>(0.5 - lean, 0.5 + lean), SIMD2<Float>(1, 0.5 - nudge)]
        let bottom: [SIMD2<Float>] = [SIMD2<Float>(0, 1), SIMD2<Float>(0.5 + nudge, 1), SIMD2<Float>(1, 1)]
        return top + middle + bottom
    }

    /// Nine node colours; a palette shorter than three colours fills every node with its first colour.
    private var nodeColors: [Color] {
        guard palette.count >= 3 else {
            return Array(repeating: palette.first ?? .clear, count: 9)
        }
        return Self.paletteLayout.map { palette[$0] }
    }
}
