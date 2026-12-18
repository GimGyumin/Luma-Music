// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// The look a generated playlist cover can take. A form only decides geometry and treatment; the colour
/// comes from the playlist itself (its first track's dominant colour), so two playlists that share a form
/// still get different covers. The raw values are persisted, so the case names are fixed.
enum PlaylistGradientShape: String, Identifiable, CaseIterable, Sendable, Codable {
    // Declaration order is the picker order (`allCases`).
    case verticalFade, diagonalSheen, radialGlow, angularSweep, duotone, mesh

    var id: String { rawValue }

    /// Short name of the form, as shown in the cover picker.
    var displayName: String {
        switch self {
        case .verticalFade: "Fade"
        case .diagonalSheen: "Sheen"
        case .radialGlow: "Glow"
        case .angularSweep: "Sweep"
        case .duotone: "Duotone"
        case .mesh: "Mesh"
        }
    }
}

/// What a gradient cover is made of: a form plus the base colour captured when the cover was chosen.
/// The colour is stored as plain sRGB components and never recomputed, so a cover keeps its look even
/// when the playlist's first track changes later. Persisted as Codable; every rendering starts from here.
struct PlaylistGradientSpec: Sendable, Equatable, Codable {
    var shape: PlaylistGradientShape
    /// sRGB channels in 0...1; their names double as the persisted coding keys.
    var red, green, blue: Double

    var baseColor: Color { Color(.sRGB, red: red, green: green, blue: blue) }

    init(shape: PlaylistGradientShape, baseColor: Color) {
        // A colour UIKit can't express as RGB falls back to a muted slate.
        let unresolved: (red: Double, green: Double, blue: Double) = (0.30, 0.32, 0.40)
        let components = baseColor.rgbComponents ?? unresolved
        self.init(shape: shape, red: components.red, green: components.green, blue: components.blue)
    }

    /// Builds a spec straight from stored components, skipping the `Color` round trip (persistence path).
    nonisolated init(shape: PlaylistGradientShape, red: Double, green: Double, blue: Double) {
        (self.shape, self.red, self.green, self.blue) = (shape, red, green, blue)
    }

    /// The brand-accent spec used both for a playlist that has no derived colour yet and for the picker's
    /// sample swatches. Callers record it as a system default rather than a user choice, so it never
    /// replaces a real pick; covers derived from tracks take a separate path.
    static func neutral(shape: PlaylistGradientShape = .verticalFade) -> PlaylistGradientSpec {
        Self(shape: shape, baseColor: Color.lumaAccent)
    }
}

/// The three shades every form is drawn from: the stored colour itself, a brighter lift of it and a
/// darker, slightly richer drop of it.
private struct GradientTones {
    let base: Color
    let highlight: Color
    let shadow: Color

    init(_ spec: PlaylistGradientSpec) {
        let seed = spec.baseColor
        self.base = seed
        self.highlight = seed.adjusted(saturation: -0.04, brightness: 0.18)
        self.shadow = seed.adjusted(saturation: 0.06, brightness: -0.24)
    }

    /// Highlight, base, shadow: the default stop order for the simple forms.
    var ramp: [Color] { [highlight, base, shadow] }

    /// `base` moved `amount` of a turn around the hue wheel.
    func rotated(by amount: Double) -> Color {
        base.adjusted(hue: amount)
    }

    /// A straight gradient through `stops` (the ramp when omitted), corner to corner unless told otherwise.
    func straight(
        _ stops: [Color]? = nil,
        from start: UnitPoint = .topLeading,
        to end: UnitPoint = .bottomTrailing
    ) -> LinearGradient {
        LinearGradient(colors: stops ?? ramp, startPoint: start, endPoint: end)
    }
}

/// Draws a `PlaylistGradientSpec`. Used live in the picker and off screen for the JPEG that becomes the
/// uploaded cover, so it stays static and deterministic. Every form is derived from the single base colour.
struct PlaylistGradientView: View {
    let spec: PlaylistGradientSpec
    /// Carousel / list previews: skip MeshGradient & AngularGradient (very expensive during sheet open).
    var lightweight: Bool = false

    var body: some View {
        let tones = GradientTones(spec)

        // The lightweight flag only matters for the three costly forms; each falls back to a straight fill.
        switch (spec.shape, lightweight) {
        case (.verticalFade, _):
            tones.straight(from: .top, to: .bottom)
        case (.diagonalSheen, _), (.mesh, true):
            tones.straight()
        case (.radialGlow, true):
            tones.straight(from: .center, to: .bottom)
        case (.radialGlow, false):
            RadialGradient(colors: tones.ramp, center: .center, startRadius: 0, endRadius: 360)
        case (.angularSweep, true):
            tones.straight([tones.base, tones.highlight, tones.shadow])
        case (.angularSweep, false):
            let sweep = [tones.base, tones.highlight, tones.rotated(by: 0.08), tones.shadow, tones.base]
            AngularGradient(colors: sweep, center: .center)
        case (.duotone, _):
            tones.straight([tones.base, tones.base.adjusted(hue: 0.10, brightness: -0.10)])
        case (.mesh, false):
            staticMesh(tones)
        }
    }

    /// Evenly spaced 3×3 control grid, row by row from the top-leading corner.
    private static let evenGrid: [SIMD2<Float>] = (0..<9).map { index in
        SIMD2<Float>(Float(index % 3) * 0.5, Float(index / 3) * 0.5)
    }

    @ViewBuilder
    private func staticMesh(_ tones: GradientTones) -> some View {
        if #available(macOS 15, iOS 18, *) {
            let layout: [Color] = [
                tones.highlight, tones.base, tones.highlight,
                tones.base, tones.rotated(by: 0.05), tones.shadow,
                tones.shadow, tones.base, tones.shadow,
            ]
            MeshGradient(width: 3, height: 3, points: Self.evenGrid, colors: layout)
        } else {
            tones.straight()
        }
    }
}

/// The moving hero cover of a gradient playlist: a 3×3 `MeshGradient` whose control points drift slowly.
/// It is kept apart from `PlaylistGradientView` so the snapshot used for the JPEG stays still. Each form
/// gets its own nine-colour arrangement of the base, light and dark shades. Only the sharp foreground moves;
/// the blurred melt below is static. Motion stops for a reduced performance budget, while the view is
/// scrolled away or covered, and outside the active scene; the points then rest on their grid.
struct AnimatedGradientHeroView: View {
    let spec: PlaylistGradientSpec

    @Environment(\.scenePhase) private var phase
    /// False while the full player (or another full cover) hides this tab;
    /// a cover does not send `onDisappear` to the views underneath it.
    @Environment(\.playbackVisualsPresented) private var surfacePresented
    /// Observed so a budget change (thermal pressure / Low Power Mode / background) stops the
    /// TimelineView instead of leaving a continuous mesh animation running.
    @State private var governor = PerformanceGovernor.shared
    @State private var inHierarchy = false
    @State private var isOnScreen = true

    /// How much larger than its frame the mesh is drawn before clipping.
    private static let overfill: CGFloat = 1.25

    private var shouldAnimate: Bool {
        guard inHierarchy, isOnScreen, phase == .active else { return false }
        return governor.budget.allowsDecorativeMotion && surfacePresented
    }

    var body: some View {
        let colors = Self.meshColors(for: spec.shape, tones: GradientTones(spec))

        Group {
            if shouldAnimate {
                // A capped frame rate keeps the drift from costing a full-rate GPU timeline.
                TimelineView(.animation(minimumInterval: LumaPerformance.meshHeroFrameInterval)) { context in
                    Self.mesh(points: Self.points(at: context.date.timeIntervalSinceReferenceDate), colors: colors)
                }
            } else {
                Self.mesh(points: Self.settledPoints, colors: colors)
            }
        }
        // The mesh is drawn 25% larger than its frame and clipped, so the outer points (which rest just
        // outside the frame) can swing inward without ever uncovering an edge.
        .scaleEffect(Self.overfill)
        .clipped()
        .onAppear { inHierarchy = true }
        .onDisappear { inHierarchy = false }
        .onScrollVisibilityChange(threshold: 0.01) { visible in
            isOnScreen = visible
        }
    }

    private static func mesh(points: [SIMD2<Float>], colors: [Color]) -> MeshGradient {
        MeshGradient(width: 3, height: 3, points: points, colors: colors)
    }

    /// One control point's motion: a resting spot plus an independent sine wave on each axis.
    private struct DriftNode {
        let rest: (x: Double, y: Double)
        let amplitude: (x: Double, y: Double)
        let speed: (x: Double, y: Double)
        let phase: (x: Double, y: Double)

        func position(at time: TimeInterval) -> SIMD2<Float> {
            let x = rest.x + amplitude.x * sin(time * speed.x + phase.x)
            let y = rest.y + amplitude.y * sin(time * speed.y + phase.y)
            return SIMD2<Float>(Float(x), Float(y))
        }

        var restPosition: SIMD2<Float> {
            SIMD2<Float>(Float(rest.x), Float(rest.y))
        }
    }

    /// Row-major nodes. Edge and corner nodes rest slightly outside the unit square so their swing stays in
    /// the overfill margin; the centre has the widest (still bounded) swing. Different speeds and phases per
    /// axis give an uneven, Lissajous-like wander with periods of roughly four to six seconds.
    private static let drift: [DriftNode] = [
        DriftNode(rest: (-0.05, -0.05), amplitude: (0.10, 0.10), speed: (1.10, 1.43), phase: (0.0, 1.9)),
        DriftNode(rest: (0.50, -0.06), amplitude: (0.13, 0.09), speed: (1.27, 1.02), phase: (2.3, 0.5)),
        DriftNode(rest: (1.05, -0.05), amplitude: (0.10, 0.10), speed: (0.97, 1.51), phase: (3.6, 2.8)),
        DriftNode(rest: (-0.06, 0.50), amplitude: (0.09, 0.13), speed: (1.33, 1.13), phase: (1.3, 4.2)),
        DriftNode(rest: (0.50, 0.50), amplitude: (0.16, 0.16), speed: (1.04, 1.39), phase: (0.7, 3.3)),
        DriftNode(rest: (1.06, 0.50), amplitude: (0.09, 0.13), speed: (1.49, 0.99), phase: (4.8, 1.2)),
        DriftNode(rest: (-0.05, 1.05), amplitude: (0.10, 0.10), speed: (1.06, 1.21), phase: (5.3, 0.3)),
        DriftNode(rest: (0.50, 1.06), amplitude: (0.13, 0.09), speed: (1.18, 1.46), phase: (2.9, 5.6)),
        DriftNode(rest: (1.05, 1.05), amplitude: (0.10, 0.10), speed: (1.41, 0.95), phase: (2.0, 4.0)),
    ]

    private static func points(at time: TimeInterval) -> [SIMD2<Float>] {
        drift.map { $0.position(at: time) }
    }

    /// Where the points sit when nothing moves.
    private static var settledPoints: [SIMD2<Float>] {
        drift.map { node in node.restPosition }
    }

    /// Three rows of three, flattened in the row-major order `MeshGradient` expects.
    private static func grid(_ top: [Color], _ middle: [Color], _ bottom: [Color]) -> [Color] {
        top + middle + bottom
    }

    /// Nine colours per form, laid out like the mesh rows, echoing that form's static look.
    private static func meshColors(for form: PlaylistGradientShape, tones: GradientTones) -> [Color] {
        let hi = tones.highlight, mid = tones.base, lo = tones.shadow
        let alt = tones.rotated(by: 0.07)
        switch form {
        case .verticalFade: return grid([hi, hi, hi], [mid, mid, mid], [lo, lo, lo])
        case .diagonalSheen: return grid([hi, hi, mid], [hi, mid, lo], [mid, lo, lo])
        case .radialGlow: return grid([lo, mid, lo], [mid, hi, mid], [lo, mid, lo])
        case .angularSweep: return grid([mid, hi, alt], [lo, mid, hi], [alt, lo, mid])
        case .duotone: return grid([mid, mid, alt], [mid, alt, alt], [alt, alt, lo])
        case .mesh: return grid([hi, mid, hi], [mid, alt, lo], [lo, mid, lo])
        }
    }
}
