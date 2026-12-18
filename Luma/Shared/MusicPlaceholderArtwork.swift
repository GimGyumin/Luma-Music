// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import SwiftUI

/// Artwork that is not there: a missing cover, or nothing playing. A flat
/// neutral square with a beamed note, without colour or gradient.
struct MusicPlaceholderArtwork: View {
    @Environment(\.colorScheme) private var colorScheme

    static func background(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(.sRGB, red: 41 / 255, green: 41 / 255, blue: 43 / 255)
            : Color(.sRGB, red: 233 / 255, green: 233 / 255, blue: 235 / 255)
    }

    static func note(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(.sRGB, red: 99 / 255, green: 98 / 255, blue: 103 / 255)
            : Color(.sRGB, red: 181 / 255, green: 180 / 255, blue: 186 / 255)
    }

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            BeamedNoteShape()
                .fill(Self.note(colorScheme))
                .frame(width: side * 0.32, height: side * 0.425)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Self.background(colorScheme))
        .accessibilityHidden(true)
    }
}

/// Two beamed eighth notes, drawn for Luma in a unit rectangle.
nonisolated struct BeamedNoteShape: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }
        var path = Path()
        // Beam and both stems as one outline.
        path.move(to: point(0.31, 0.19))
        path.addQuadCurve(to: point(0.38, 0.145), control: point(0.31, 0.165))
        path.addLine(to: point(0.93, 0.005))
        path.addQuadCurve(to: point(1.0, 0.04), control: point(1.0, -0.012))
        path.addLine(to: point(1.0, 0.66))
        path.addLine(to: point(0.915, 0.66))
        path.addLine(to: point(0.915, 0.275))
        path.addLine(to: point(0.395, 0.41))
        path.addLine(to: point(0.395, 0.82))
        path.addLine(to: point(0.31, 0.82))
        path.closeSubpath()
        // Note heads, each leaning on its stem.
        for (right, bottom) in [(0.395, 1.0), (1.0, 0.845)] {
            var head = Path()
            head.addEllipse(in: CGRect(x: -0.2, y: -0.095, width: 0.4, height: 0.19))
            let transform = CGAffineTransform(translationX: rect.minX + (right - 0.2) * rect.width,
                                              y: rect.minY + (bottom - 0.105) * rect.height)
                .scaledBy(x: rect.width, y: rect.height)
                .rotated(by: -0.18)
            path.addPath(head.applying(transform))
        }
        return path
    }
}
