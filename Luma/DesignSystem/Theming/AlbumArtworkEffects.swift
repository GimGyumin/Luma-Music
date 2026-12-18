// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import SwiftUI

extension Color {
    nonisolated init(albumRGB: AlbumThemeRGB) {
        self.init(.sRGB, red: Double(albumRGB.red) / 255, green: Double(albumRGB.green) / 255,
                  blue: Double(albumRGB.blue) / 255)
    }
}

enum AlbumTallArtworkMask {
    private static let stops = AlbumThemeEngine.tallMask.map {
        Gradient.Stop(color: .white.opacity($0.opacity), location: $0.location)
    }
    private static let transitionStops = AlbumThemeEngine.tallMask.reversed().enumerated().map { index, stop in
        Gradient.Stop(color: .white.opacity(stop.opacity), location: Double(index) / Double(stops.count - 1))
    }

    static var gradient: LinearGradient {
        LinearGradient(stops: stops, startPoint: .bottom, endPoint: .top)
    }

    static var transition: LinearGradient {
        LinearGradient(stops: transitionStops, startPoint: .top, endPoint: .bottom)
    }
}

/// Use the measured contrast and border inside Luma's existing rounded sleeve.
struct AlbumCoverDepth: ViewModifier {
    let effects: ArtworkVisualEffects?
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        content.overlay {
            if let effects {
                let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                shape.fill(LinearGradient(colors: [.clear, .black.opacity(effects.contrastGradientOpacity)],
                                          startPoint: .top, endPoint: .bottom))
                    .overlay { shape.strokeBorder(.white.opacity(effects.baseBorderOpacity), lineWidth: 1) }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}
