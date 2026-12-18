// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import AppIntents
import WidgetKit

/// Shared copy and chrome used by every widget family so the extension keeps one
/// visual language even though it does not link the app's string catalog.
enum WidgetChrome {
    static var isKorean: Bool {
        Locale.preferredLanguages.first?.hasPrefix("ko") == true
    }

    static func text(korean: String, english: String) -> String {
        isKorean ? korean : english
    }

    static var nowPlaying: String { text(korean: "지금 재생 중", english: "Now Playing") }
    static var recentlyPlayed: String { text(korean: "최근 재생된 항목", english: "Recently Played") }
    static var play: String { text(korean: "재생", english: "Play") }
    static var pause: String { text(korean: "일시 정지", english: "Pause") }
}

/// Widget surface. A playback card is a smooth two-stop gradient of the
/// cover's colour; Pins and Recommendations use the neutral card.
struct WidgetCardBackground: View {
    var palette: WidgetArtworkPalette? = nil
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if let palette {
            LinearGradient(colors: [palette.top, palette.bottom], startPoint: .top, endPoint: .bottom)
        } else if colorScheme == .dark {
            LinearGradient(colors: [WidgetArtworkPalette.neutral.top, WidgetArtworkPalette.neutral.bottom],
                           startPoint: .top, endPoint: .bottom)
        } else {
            LinearGradient(colors: [.white, Color(.sRGB, red: 0.95, green: 0.95, blue: 0.97)],
                           startPoint: .top, endPoint: .bottom)
        }
    }
}

/// Applies the widget background and keeps text readable on it.
///
/// - Full colour: a playback card is dark in both appearances (lightness ≤ 0.45),
///   so its content uses the dark scheme.
/// - Accented / vibrant (tinted Home Screen, Lock Screen, StandBy night): the
///   system removes or recolours the container background, so no cover colour
///   or forced scheme is applied and the system keeps text legible.
struct WidgetArtworkBackground: ViewModifier {
    let palette: WidgetArtworkPalette?
    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.colorScheme) private var systemScheme

    private var effective: WidgetArtworkPalette? { renderingMode == .fullColor ? palette : nil }

    func body(content: Content) -> some View {
        content
            .environment(\.colorScheme, effective == nil ? systemScheme : .dark)
            .containerBackground(for: .widget) {
                WidgetCardBackground(palette: effective)
            }
    }
}

extension View {
    func lumaWidgetBackground(_ palette: WidgetArtworkPalette? = nil) -> some View {
        modifier(WidgetArtworkBackground(palette: palette))
    }
}

/// Apple Music–style square cover (continuous corners, subtle lift).
struct WidgetCoverArtView: View {
    let image: PlatformImage?
    var cornerRadius: CGFloat = 12

    var body: some View {
        Group {
            if let image {
                Image(platformImage: image)
                    .resizable()
                    // Tinted Home Screen: show the cover as a desaturated image in
                    // the user's tint instead of a flat silhouette.
                    .widgetAccentedRenderingMode(.accentedDesaturated)
                    .aspectRatio(contentMode: .fill)
            } else {
                MusicPlaceholderArtwork()
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

/// The small monochrome music note that anchors every card's top-right corner.
struct WidgetMusicNote: View {
    var size: CGFloat = 22

    var body: some View {
        Image(systemName: "music.note")
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(.primary.opacity(0.92))
    }
}

/// Capsule Play / Pause label on the featured area of a playback card.
struct WidgetPlayPillLabel: View {
    let title: String
    var systemImage: String = "play.fill"
    var height: CGFloat = 30

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: systemImage)
                .font(.system(size: height * 0.46, weight: .bold))
            Text(title)
                .font(.system(size: height * 0.5, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, height * 0.52)
        .frame(height: height)
        .background(.primary.opacity(0.12), in: Capsule())
    }
}

/// Capsule play/pause control backed by the shared audio-playback intent.
struct WidgetPlayPillButton: View {
    let isPlaying: Bool
    var height: CGFloat = 30

    var body: some View {
        Button(intent: PlayPauseIntent()) {
            WidgetPlayPillLabel(
                title: isPlaying ? WidgetChrome.pause : WidgetChrome.play,
                systemImage: isPlaying ? "pause.fill" : "play.fill",
                height: height
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isPlaying ? Text(WidgetChrome.pause) : Text(WidgetChrome.play))
    }
}

/// Circular play affordance used at the trailing edge of compact list rows.
struct WidgetCircularPlayIndicator: View {
    var size: CGFloat = 26

    var body: some View {
        Image(systemName: "play.fill")
            .font(.system(size: size * 0.42, weight: .bold))
            .foregroundStyle(.primary.opacity(0.88))
            .frame(width: size, height: size)
            .background(.primary.opacity(0.12), in: Circle())
    }
}

/// Compact header used by Recommendations and Pins.
struct WidgetSectionHeader: View {
    let title: String
    var noteSize: CGFloat = 18

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(title)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 6)
            WidgetMusicNote(size: noteSize)
        }
    }
}
