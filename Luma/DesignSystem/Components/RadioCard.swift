// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic
import OSLog

/// A tile for one internet radio station: its artwork (or a radio-waves placeholder) with the station name
/// along the bottom. Tapping it starts the stream.
struct RadioCard: View {
    let station: InternetRadioStation

    @Environment(\.appContainer) private var container

    private static let tileWidth: CGFloat = 140
    private static let tileHeight: CGFloat = 160

    /// Blue-to-teal wash behind the placeholder symbol.
    private static let placeholderColors: [Color] = [
        Color(.sRGB, red: 0.161, green: 0.475, blue: 1.0),
        Color(.sRGB, red: 0.000, green: 0.588, blue: 0.533),
    ]

    var body: some View {
        Button {
            Task { await startPlayback() }
        } label: {
            ZStack(alignment: .bottomLeading) {
                artwork
                nameCaption
            }
            .frame(width: Self.tileWidth, height: Self.tileHeight)
            .clipShape(RoundedRectangle(cornerRadius: LumaCornerRadius.large, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Play \(station.name)")
    }

    /// The station's cover id, when the server gives a non-empty one.
    private var coverId: String? {
        guard let id = station.coverArt, !id.isEmpty else { return nil }
        return id
    }

    @ViewBuilder
    private var artwork: some View {
        if let coverId {
            ZStack {
                Color.black
                CoverArtCard(id: coverId, size: Self.tileHeight)
            }
            .frame(width: Self.tileWidth, height: Self.tileHeight)
            .clipped()
        } else {
            placeholderArtwork
        }
    }

    private var placeholderArtwork: some View {
        LinearGradient(colors: Self.placeholderColors, startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.system(size: 44))
                    .foregroundStyle(.white.opacity(0.25))
            }
    }

    /// The station name over a dark fade, so it reads on any artwork.
    private var nameCaption: some View {
        Text(station.name)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(2)
            .shadow(color: .black.opacity(0.5), radius: 3, y: 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(LumaSpacing.s)
            .background(captionFade)
    }

    private var captionFade: LinearGradient {
        LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom)
    }

    private func startPlayback() async {
        guard let container else { return }
        HapticFeedback.medium.trigger()
        do {
            try await container.playerService.playRadio(station)
        } catch {
            Logger.radio.error("RadioCard: playRadio failed — \(error)")
        }
    }
}
