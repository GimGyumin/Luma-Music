// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Produces the artwork attached to the yearly Wrapped server playlist.
@MainActor
enum WrappedCoverRenderer {
    /// The cover for `year` as JPEG data: 600×600 points rendered at 2×, always in the
    /// dark appearance. `nil` when rendering fails.
    static func generateCoverData(year: Int) -> Data? {
        let artwork = WrappedCoverImage(year: year)
            .frame(width: 600, height: 600)
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: artwork)
        renderer.scale = 2
        return renderer.uiImage?.jpegData(compressionQuality: 0.85)
    }
}

// MARK: - WrappedCoverImage

private struct WrappedCoverImage: View {
    let year: Int

    /// Evenly spaced 3×3 control points, row by row from the top-leading corner.
    private static let meshPoints: [SIMD2<Float>] = (0..<9).map { node in
        SIMD2(Float(node % 3) * 0.5, Float(node / 3) * 0.5)
    }

    /// Palette entry for each mesh node: a diagonal sweep from the first colour at the
    /// top-leading corner through the second to the third at the bottom-trailing corner,
    /// matching `MeshGradientBackground`.
    private static let nodePalette = [0, 0, 1,
                                      0, 1, 1,
                                      1, 2, 2]

    private var palette: [Color] { WrappedYearPalette.colors(for: year) }

    private var meshColors: [Color] {
        let base = palette
        return Self.nodePalette.map { base[$0] }
    }

    var body: some View {
        ZStack {
            gradient
            lettering
        }
    }

    @ViewBuilder
    private var gradient: some View {
        if #available(iOS 18, macOS 15, *) {
            MeshGradient(width: 3, height: 3, points: Self.meshPoints, colors: meshColors)
        } else {
            LinearGradient(colors: palette, startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    private var lettering: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Luma Wrapped")
                .font(Self.rounded(size: 32, weight: .bold))
                .foregroundStyle(.white)
            Spacer()
            Text(String(year))
                .font(Self.rounded(size: 200, weight: .black))
                .kerning(-4)
                .foregroundStyle(.white.opacity(0.95))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(40)
    }

    private static func rounded(size: CGFloat, weight: Font.Weight) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}
