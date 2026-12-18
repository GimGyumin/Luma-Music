// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Round stand-in for an artist without a photo: a two-colour gradient picked from the artist's name, so the
/// same artist always gets the same colours, with up to two initials on top.
struct ArtistPlaceholderView: View {
    let name: String
    let size: CGFloat

    /// One HSB colour of a placeholder gradient.
    private struct Swatch {
        let hue: Double
        let saturation: Double
        let brightness: Double

        init(_ hue: Double, _ saturation: Double, _ brightness: Double) {
            self.hue = hue
            self.saturation = saturation
            self.brightness = brightness
        }

        var color: Color {
            Color(hue: hue, saturation: saturation, brightness: brightness)
        }
    }

    /// Top-leading and bottom-trailing stops; a name's checksum picks one row.
    private static let swatchPairs: [(start: Swatch, end: Swatch)] = [
        (Swatch(0.60, 0.55, 0.75), Swatch(0.70, 0.60, 0.55)),
        (Swatch(0.08, 0.70, 0.85), Swatch(0.02, 0.65, 0.60)),
        (Swatch(0.35, 0.55, 0.70), Swatch(0.42, 0.60, 0.50)),
        (Swatch(0.75, 0.50, 0.80), Swatch(0.82, 0.55, 0.55)),
        (Swatch(0.52, 0.60, 0.72), Swatch(0.57, 0.65, 0.52)),
        (Swatch(0.14, 0.65, 0.88), Swatch(0.10, 0.70, 0.62)),
        (Swatch(0.92, 0.50, 0.80), Swatch(0.97, 0.55, 0.58)),
        (Swatch(0.45, 0.45, 0.75), Swatch(0.50, 0.50, 0.55)),
    ]

    /// Sum of the name's Unicode scalar values (wrapping on overflow), made non-negative.
    private var nameChecksum: Int {
        var total = 0
        for scalar in name.unicodeScalars {
            total = total &+ Int(scalar.value)
        }
        return abs(total)
    }

    private var gradientStops: [Color] {
        let pair = Self.swatchPairs[nameChecksum % Self.swatchPairs.count]
        return [pair.start.color, pair.end.color]
    }

    /// First letter of each of the first two words, upper-cased.
    private var initials: String {
        let leadingLetters = name.split(separator: " ").prefix(2).compactMap { $0.first }
        return String(leadingLetters).uppercased()
    }

    var body: some View {
        Circle()
            .fill(LinearGradient(colors: gradientStops, startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
            .overlay {
                initialsText
            }
    }

    private var initialsText: some View {
        Text(initials)
            .font(.system(size: size * 0.35, weight: .semibold, design: .rounded))
            .foregroundStyle(.white.opacity(0.9))
    }
}
