// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// The immersive sleeve sits above the shared Luma Flow surface.
struct ImmersiveNowPlayingArtwork: View {
    let coverArtId: String
    let initialImage: PlatformImage?
    let metrics: ImmersivePlayerMetrics

    var body: some View {
        let width = metrics.size.width
        Group {
            if let initialImage {
                Image(platformImage: initialImage).resizable().scaledToFit()
            } else {
                CoverArtView(id: coverArtId, size: ArtworkTier.hero.decodePixels, tier: .hero,
                             contentMode: .fit, isPlaybackCover: true)
            }
        }
        .frame(width: width, height: width)
        .clipped()
        .mask {
            LinearGradient(stops: [
                .init(color: .black, location: 0),
                .init(color: .black, location: ImmersivePlayerMetrics.blendStart),
                .init(color: .black.opacity(0.85), location: 0.82),
                .init(color: .black.opacity(0.15), location: 0.96),
                .init(color: .clear, location: 1)
            ], startPoint: .top, endPoint: .bottom)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A sharp sleeve starting at the top with a backdrop sampled from its lower edge.
/// The lower extension never includes the center portrait or stretched lettering.
///
/// This is the Release player background used when the lyrics surface is off.
/// It deliberately stays separate from the Luma Flow material: the player keeps a
/// stable, artwork-led backdrop while lyrics/queue use the animated background.
struct ImmersiveNowPlayingBackground: View {
    let coverArtId: String
    let initialImage: PlatformImage?
    let fallbackColor: Color
    let metrics: ImmersivePlayerMetrics
    var lowerEdgeRGB: Int? = nil
    var showsArtwork = true
    var artworkHeightRatio: CGFloat = 1
    var artworkTopFill: Color? = nil

    private var extensionExposure: Double {
        Self.extensionExposure(lowerEdgeRGB: lowerEdgeRGB)
    }

    private static func extensionExposure(lowerEdgeRGB: Int?) -> Double {
        guard let rgb = lowerEdgeRGB else { return 0.60 }
        let peak = Double(max((rgb >> 16) & 255, (rgb >> 8) & 255, rgb & 255)) / 255
        return min(1, 0.60 / max(peak, 0.01))
    }

    var body: some View {
        let width = metrics.size.width
        let height = metrics.size.height
        ZStack(alignment: .top) {
            Color.black
            fallbackColor
                .mask {
                    LinearGradient(colors: [.clear, .clear, .white], startPoint: .top, endPoint: .bottom)
                }
            if let artworkTopFill {
                // Finish the fill behind the opaque artwork so the two fade edges never meet.
                let filledHeight = metrics.immersiveArtworkTop + metrics.immersiveArtworkTopBlend
                let fillHeight = filledHeight + LumaSpacing.m
                artworkTopFill.frame(height: fillHeight)
                    .mask {
                        LinearGradient(stops: [
                            .init(color: .black, location: filledHeight / fillHeight),
                            .init(color: .clear, location: 1)
                        ], startPoint: .top, endPoint: .bottom)
                    }
            }
            lowerEdgeStrip(width: width)
                .scaleEffect(x: 1, y: height / max(1, width * ImmersivePlayerMetrics.edgeBand), anchor: .top)
                .frame(width: width, height: height, alignment: .top)
                .clipped()
                .blur(radius: width * 0.09, opaque: true)
                // Dim only after the sharp sleeve has fully handed off to the
                // extension. Multiplying the entire extension created a visible
                // dark band inside the artwork's crossfade.
                .overlay {
                    let end = min(1, (metrics.immersiveArtworkTop + width * artworkHeightRatio) / max(height, 1))
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .clear, location: end),
                        .init(color: .black.opacity(1 - extensionExposure), location: min(1, end + 0.12)),
                        .init(color: .black.opacity(1 - extensionExposure), location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                }
                .mask {
                    let start = min(1, (metrics.immersiveArtworkTop + width * artworkHeightRatio * 0.65) / max(height, 1))
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .clear, location: start),
                        .init(color: .white, location: min(1, start + 0.12)),
                        .init(color: .white, location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                }
            if showsArtwork {
                artwork(width: width)
                .mask {
                    LinearGradient(stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: ImmersivePlayerMetrics.blendStart),
                        .init(color: .black.opacity(0.85), location: 0.82),
                        .init(color: .black.opacity(0.15), location: 0.96),
                        .init(color: .clear, location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                }
            }
            Self.controlShade(lowerEdgeRGB: lowerEdgeRGB, brightArtwork: metrics.brightArtwork)
        }
        .frame(width: width, height: height, alignment: .top)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    static func controlShade(lowerEdgeRGB: Int?, brightArtwork: Bool = false) -> LinearGradient {
        let wash = 1 - 0.70 * extensionExposure(lowerEdgeRGB: lowerEdgeRGB)
        return LinearGradient(stops: [
            .init(color: .black.opacity(0.10), location: 0),
            .init(color: .black.opacity(0.10), location: brightArtwork ? 0.42 : 0.45),
            .init(color: .black.opacity(wash), location: 0.568),
            .init(color: .black.opacity(max(0.34, wash)), location: 0.62),
            .init(color: .black.opacity(0.64), location: 1)
        ], startPoint: .top, endPoint: .bottom)
    }

    private func artwork(width: CGFloat) -> some View {
        Group {
            if let initialImage {
                Image(platformImage: initialImage).resizable().scaledToFit()
            } else {
                CoverArtView(id: coverArtId, size: ArtworkTier.hero.decodePixels, tier: .hero, contentMode: .fit, isPlaybackCover: true)
            }
        }
        .frame(width: width, height: width * artworkHeightRatio)
        .clipped()
    }

    private func lowerEdgeStrip(width: CGFloat) -> some View {
        let band = width * ImmersivePlayerMetrics.edgeBand
        let artworkHeight = width * artworkHeightRatio
        return artwork(width: width)
            .offset(y: -(artworkHeight - band))
            .frame(width: width, height: band, alignment: .top)
            .clipped()
    }
}
