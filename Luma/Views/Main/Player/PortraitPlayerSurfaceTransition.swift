// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import SwiftUI

enum PortraitPlayerSurfaceMotion {
    static let artwork: Animation = .spring(response: 0.48, dampingFraction: 0.86)

    /// Returning to the full cover from lyrics or the queue. A 60 fps recording of
    /// Apple Music (docs/APPLE_RESEARCH_APPLICATION_AUDIT.md) shows this direction
    /// as a quick settle with no overshoot — about 50 % at 60 ms, 90 % at 110 ms and
    /// 99 % at 275 ms — while leaving the cover for a thumbnail is the slower,
    /// continuous move (99 % at about 450 ms) that `artwork` already follows. An
    /// ease-out of 0.28 s reproduces the measured entry curve; these are measured
    /// approximations, not Apple constants.
    static let artworkReturn: Animation = .easeOut(duration: 0.28)

    /// The cover animation for a move to `surface`, chosen by direction.
    static func artwork(toward surface: PlayerSurface) -> Animation {
        surface == .player ? artworkReturn : artwork
    }

    static let queue: Animation = .easeInOut(duration: 0.24)
    static let lyrics: Animation = .easeOut(duration: 0.38)
    static let header: Animation = .easeOut(duration: 0.22)
    static let selection: Animation = .easeInOut(duration: 0.20)
    static let reduced: Animation = .easeInOut(duration: 0.16)
    static let lyricsBlur: CGFloat = 10
    static let lyricsTravel: CGFloat = LumaSpacing.m
}

/// One persistent image retargets from its current presentation position. The
/// transparent header button and the main artwork's swipe target stay in layout;
/// neither owns a separate image or participates in the morph.
struct PortraitPlayerMovingCover: View {
    let coverArtID: String
    let initialImage: PlatformImage?
    let metrics: ImmersivePlayerMetrics
    let surface: PlayerSurface
    let immersive: Bool
    let playing: Bool
    let reduceMotion: Bool
    let lowerEdgeRGB: Int?
    var loadingEnabled: Bool = true
    var dedicatedArtwork: LoadedAppleArtwork? = nil
    var waitsForArtwork = false
    var motion: MotionArtworkSelection? = nil
    var motionAllowsNetwork = false
    var showsEmptyArtwork = false

    var body: some View {
        ZStack {
            if reduceMotion {
                // A crossfade between stationary endpoints, without moving a large
                // object across the screen. Both reuse the same prepared artwork.
                cover(at: .player)
                    .animation(nil, value: playing)
                    .opacity(surface == .player ? 1 : 0)
                    .animation(PortraitPlayerSurfaceMotion.reduced, value: surface == .player)
                cover(at: surface == .lyrics ? .lyrics : .queue)
                    .opacity(surface == .player ? 0 : 1)
                    .animation(PortraitPlayerSurfaceMotion.reduced, value: surface == .player)
            } else {
                cover(at: surface)
                    .id(coverArtID)
                    .transition(.opacity)
                    .animation(.spring(response: 0.5, dampingFraction: 0.86), value: playing)
                    .animation(PortraitPlayerSurfaceMotion.artwork(toward: surface), value: surface)
                    // A queue jump crossfades the outgoing sleeve instead of
                    // flashing a placeholder while the next image resolves.
                    .animation(PortraitPlayerSurfaceMotion.artwork, value: coverArtID)
            }
        }
        .frame(width: metrics.size.width, height: metrics.size.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func cover(at destination: PlayerSurface) -> some View {
        let waits = destination == .player && waitsForArtwork
        let sleeve = immersive && destination == .player && !waits && !showsEmptyArtwork
        let artwork = sleeve ? dedicatedArtwork : nil
        let rect = metrics.coverFrame(for: destination, immersive: sleeve, playing: playing,
                                      artworkHeightRatio: artwork?.heightRatio ?? 1)
        let radius = sleeve ? 0 : (destination == .player
            ? ImmersivePlayerMetrics.standardArtworkCornerRadius * (playing ? 1 : PlayerArtworkPlaybackModifier.pausedScale)
            : LumaCornerRadius.standard)
        return Group {
            if showsEmptyArtwork {
                EmptyPlayerArtwork()
            } else if waits {
                ProgressView().tint(.white)
            } else {
                CoverArtView(id: coverArtID, size: ArtworkTier.hero.decodePixels, tier: .hero,
                             initialImage: initialImage, contentMode: sleeve ? .fit : .fill,
                             loadingEnabled: loadingEnabled && artwork == nil, overrideImage: artwork?.image,
                             isPlaybackCover: true)
            }
        }
            .frame(width: rect.width, height: rect.height)
            .overlay {
                // Transport changes resize the visible cover without replacing its video.
                if let motion, surface == .player, destination == .player, !waits {
                    MotionArtworkLayer(selection: motion, allowNetwork: motionAllowsNetwork)
                }
            }
            .overlay {
                ImmersiveNowPlayingBackground.controlShade(lowerEdgeRGB: lowerEdgeRGB,
                                                          brightArtwork: metrics.brightArtwork)
                    .frame(width: metrics.size.width, height: metrics.size.height)
                    .offset(y: metrics.size.height / 2 - rect.midY) // grid: ok match the full-height sleeve shade
                    .opacity(sleeve ? 1 : 0)
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .modifier(PortraitSleeveFade(amount: sleeve ? 1 : 0,
                                        topBlend: sleeve ? metrics.immersiveArtworkTopBlend / max(1, rect.height) : 0))
            .overlay {
                RoundedRectangle(cornerRadius: radius)
                    .stroke(Color.lumaCoverBorder, lineWidth: 1)
                    .opacity(destination == .player ? 0 : 1)
            }
            .position(x: rect.midX, y: rect.midY) // grid: ok animated full-viewport artwork coordinates
    }
}

private struct PortraitSleeveFade: AnimatableModifier {
    var amount: Double
    let topBlend: CGFloat
    var animatableData: Double {
        get { amount }
        set { amount = newValue }
    }

    func body(content: Content) -> some View {
        let strength = min(1, max(0, amount))
        // Remove the existing full-bleed bottom feather as the cover lands
        // in the header, while keeping its exact appearance at full size.
        content.mask {
            LinearGradient(stops: [
                .init(color: .black.opacity(topBlend > 0 ? 1 - strength : 1), location: 0),
                .init(color: .black, location: topBlend),
                .init(color: .black, location: ImmersivePlayerMetrics.blendStart),
                .init(color: .black.opacity(1 - 0.15 * strength), location: 0.82),
                .init(color: .black.opacity(1 - 0.85 * strength), location: 0.96),
                .init(color: .black.opacity(1 - strength), location: 1)
            ], startPoint: .top, endPoint: .bottom)
        }
    }
}
