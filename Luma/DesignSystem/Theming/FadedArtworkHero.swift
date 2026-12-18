// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import UIKit

/// The fade spans the title and its supporting information. Layout anchors keep
/// it aligned with real text bounds, including multi-line/accessibility titles.
struct FadedArtworkHero<Information: View>: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    let coverArtId: String
    let initialImage: PlatformImage?
    let externalImage: PlatformImage?
    /// Native tall artwork keeps its own aspect ratio instead of being cropped
    /// into the square sleeve slot. Nil keeps the existing square layout.
    let externalArtworkHeightRatio: CGFloat?
    let background: Color
    let edgeColor: Color
    let topColor: Color
    let extendsAboveArtwork: Bool
    var topInsetPoints: CGFloat?
    let title: String
    let titleColor: Color?
    let treatment: FadedArtworkTreatment
    /// 0 = sharp, 1 = blurred artwork. The title and information are never blurred.
    var artworkBlurProgress: CGFloat = 0
    /// 0 = artwork visible, 1 = page background. Only the artwork/background
    /// group fades; the title, buttons and track list stay fully opaque.
    var artworkFadeProgress: CGFloat = 0
    private let artworkReveal: CoverArtReveal?
    private let motion: MotionArtworkSelection?
    private let motionAllowsNetwork: Bool
    private let information: Information

    init(coverArtId: String, initialImage: PlatformImage?, background: Color, title: String,
         treatment: FadedArtworkTreatment = .textured, edgeColor: Color? = nil, topColor: Color? = nil,
         topInsetPoints: CGFloat? = nil, extendsAboveArtwork: Bool = true,
         artworkBlurProgress: CGFloat = 0, artworkFadeProgress: CGFloat = 0,
         artworkReveal: CoverArtReveal? = nil, externalImage: PlatformImage? = nil,
         externalArtworkHeightRatio: CGFloat? = nil, titleColor: Color? = nil,
         motion: MotionArtworkSelection? = nil, motionAllowsNetwork: Bool = false,
         @ViewBuilder information: () -> Information) {
        self.coverArtId = coverArtId
        self.initialImage = initialImage
        self.externalImage = externalImage
        self.externalArtworkHeightRatio = externalArtworkHeightRatio
        self.background = background
        self.edgeColor = edgeColor ?? background
        self.topColor = topColor ?? edgeColor ?? background
        self.topInsetPoints = topInsetPoints
        self.extendsAboveArtwork = extendsAboveArtwork
        self.title = title
        self.titleColor = titleColor
        self.treatment = treatment
        self.artworkBlurProgress = artworkBlurProgress
        self.artworkFadeProgress = artworkFadeProgress
        self.artworkReveal = artworkReveal
        self.motion = motion
        self.motionAllowsNetwork = motionAllowsNetwork
        self.information = information()
    }

    private var topInsetFraction: CGFloat {
        LumaAlbumLayout.fadedTopInset(for: treatment)
    }

    /// Only a downloaded native tall preview opts into the tall slot. Server
    /// covers and square previews keep the existing square sleeve geometry.
    private var tallArtworkHeightRatio: CGFloat? {
        guard externalImage != nil, let ratio = externalArtworkHeightRatio,
              ratio.isFinite, ratio > 1 else { return nil }
        return ratio
    }

    private var artworkHeightRatio: CGFloat { tallArtworkHeightRatio ?? 1 }

    /// Height reserved before the title. The square layout keeps its original
    /// proportions; tall artwork reserves its real height with a short overlap
    /// so the bottom edge fades into the title block.
    private var headingHeightFraction: CGFloat {
        LumaAlbumLayout.fadedHeadingHeightFraction(
            externalArtworkHeightRatio: tallArtworkHeightRatio,
            hasTopInset: topInsetPoints != nil,
            treatment: treatment
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            Color.clear
                .aspectRatio(1 / headingHeightFraction, contentMode: .fit)
                .accessibilityHidden(true)
            if extendsAboveArtwork, let topInsetPoints, tallArtworkHeightRatio == nil {
                Color.clear.frame(height: topInsetPoints).accessibilityHidden(true)
            }
            Text(title)
                .font(.lumaFadedAlbumTitle)
                .foregroundStyle(titleColor ?? (LumaColors.prefersLightControl(on: background) ? Color.white : Color.black))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, LumaSpacing.xl)
                .padding(.vertical, LumaSpacing.xs)
                .accessibilityAddTraits(.isHeader)
                .anchorPreference(key: FadedArtworkLayoutKey.self, value: .bounds) { .init(title: $0) }
            information
                .transformAnchorPreference(key: FadedArtworkLayoutKey.self, value: .bounds) { anchors, bounds in
                    anchors.information = bounds
                }
        }
        .backgroundPreferenceValue(FadedArtworkLayoutKey.self) { anchors in
            GeometryReader { geometry in
                let width = geometry.size.width
                let imageScale = treatment == .photographic ? LumaAlbumLayout.photographicArtworkScale : 1
                let squareTopInset = topInsetPoints.map {
                    $0 + (treatment == .photographic ? 0 : width * LumaAlbumLayout.fadedWindowArtworkHeadroom)
                } ?? width * topInsetFraction
                let nativeHeadroom = tallArtworkHeightRatio == nil ? 0 : width * LumaAlbumLayout.fadedTallArtworkHeadroom
                let topInset = tallArtworkHeightRatio == nil && extendsAboveArtwork ? squareTopInset : nativeHeadroom
                let artworkHeight = width * imageScale * artworkHeightRatio
                let artworkBottom = topInset + artworkHeight
                let continuationStart = artworkBottom - width * imageScale * LumaAlbumLayout.fadedBottomBlend
                let titleFrame = anchors.title.map { geometry[$0] }
                let informationFrame = anchors.information.map { geometry[$0] }
                let detailsFrame = anchors.details.map { geometry[$0] }
                let fadeStart = max(0, (titleFrame?.minY ?? geometry.size.height) - width * LumaAlbumLayout.fadedTitleLeadIn)
                let fadeEnd = min(geometry.size.height,
                                  detailsFrame.map { $0.maxY + width * LumaAlbumLayout.fadedDetailsTail }
                                  ?? informationFrame?.maxY ?? geometry.size.height)
                let titleStart = (titleFrame?.minY ?? fadeStart) - fadeStart
                let titleStop = max(0.01, min(0.25, titleStart / max(1, fadeEnd - fadeStart)))
                let solidTitle = reduceTransparency || contrast == .increased
                let tallFade = LumaAlbumLayout.fadedTallArtworkFadeRange(
                    width: width,
                    artworkBottom: min(geometry.size.height, artworkBottom),
                    title: titleFrame ?? CGRect(x: 0, y: width * headingHeightFraction, width: width, height: 0),
                    details: detailsFrame,
                    strongContrast: solidTitle
                )
                ZStack(alignment: .top) {
                    background
                    ZStack(alignment: .top) {
                        // Continue only the prepared top color. Stretching a strip
                        // repeats lettering (e.g. a logo at the very top of the sleeve).
                        if tallArtworkHeightRatio == nil && topInset > 0 {
                            topColor.frame(height: topInset + width * imageScale * LumaAlbumLayout.fadedTopBlend)
                        }
                        // Extend a color, not the last rows of the bitmap. Stretching
                        // those rows duplicates printed letters below the real cover.
                        if tallArtworkHeightRatio == nil {
                            edgeColor
                                .frame(height: max(0, geometry.size.height - continuationStart))
                                .offset(y: continuationStart)
                        }
                        artworkLayers(width: width, imageScale: imageScale, topInset: topInset)
                        if nativeHeadroom > 0 {
                            nativeTopEdge(width: width, headroom: nativeHeadroom)
                        }
                    }
                    .frame(height: geometry.size.height, alignment: .top)
                    // Fade one assembled cover, not each overlapping color/image
                    // separately. Otherwise the continuation rectangles show seams
                    // through translucent artwork while scrolling.
                    .compositingGroup()
                    .mask(alignment: .top) {
                        if tallArtworkHeightRatio != nil {
                            VStack(spacing: 0) {
                                Color.white.frame(height: tallFade.lowerBound)
                                AlbumTallArtworkMask.transition
                                    .frame(height: tallFade.upperBound - tallFade.lowerBound)
                            }
                            .frame(maxWidth: .infinity)
                        } else {
                            Color.white
                        }
                    }
                    .opacity(1 - min(max(artworkFadeProgress, 0), 1))
                    if tallArtworkHeightRatio == nil {
                        // Keep the title/button scrim outside the artwork fade group.
                        // Establish the page tone before the title when stronger readability is requested.
                        LinearGradient(stops: [
                            .init(color: .clear, location: 0),
                            .init(color: background.opacity(solidTitle ? 1 : 0.65), location: titleStop),
                            .init(color: background.opacity(solidTitle ? 1 : 0.90), location: 0.70),
                            .init(color: background, location: 1)
                        ], startPoint: .top, endPoint: .bottom)
                        .frame(height: max(0, fadeEnd - fadeStart))
                        .offset(y: fadeStart)
                        background
                            .frame(height: max(0, geometry.size.height - fadeEnd))
                            .offset(y: fadeEnd)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .clipped()
    }

    private func artworkLayers(width: CGFloat, imageScale: CGFloat, topInset: CGFloat) -> some View {
        let blur = min(max(artworkBlurProgress, 0), 1)
        let blurRadius = 28 * min(max(width / 390, 0.85), 1.8)
        return ZStack {
            // Keep the base opaque: a blurred overlay at alpha b already leaves
            // (1 - b) of the sharp image. Fading both makes their combined alpha
            // dip to 0.75 midway and exposes the hard edges of the backing colors.
            artwork(width: width)
            artwork(width: width)
                .blur(radius: blurRadius, opaque: true)
                .opacity(blur)
            if let motion {
                MotionArtworkLayer(selection: motion, allowNetwork: motionAllowsNetwork,
                                   isVisible: artworkFadeProgress < 0.9)
                    .frame(width: width, height: width * artworkHeightRatio)
                    .opacity(1 - blur)
            }
        }
        .compositingGroup()
        .mask {
            if tallArtworkHeightRatio != nil {
                Color.white
            } else {
                LinearGradient(stops: [
                    .init(color: topInset > 0 ? .clear : .white, location: 0),
                    .init(color: .white, location: LumaAlbumLayout.fadedTopBlend),
                    .init(color: .white, location: 1 - LumaAlbumLayout.fadedBottomBlend),
                    .init(color: .clear, location: 1)
                ], startPoint: .top, endPoint: .bottom)
            }
        }
        .scaleEffect(imageScale, anchor: .top)
        .offset(y: topInset)
    }

    private func nativeTopEdge(width: CGFloat, headroom: CGFloat) -> some View {
        // Mirror the sleeve's top edge at its original scale so its texture
        // meets the image without a blurred or stretched band.
        return artwork(width: width)
            .frame(width: width, height: headroom, alignment: .top)
            .clipped()
            .scaleEffect(x: 1, y: -1)
    }

    @ViewBuilder
    private func artwork(width: CGFloat) -> some View {
        if let externalImage {
            Image(platformImage: externalImage)
                .resizable()
                .scaledToFit()
                .frame(width: width, height: width * artworkHeightRatio)
        } else {
            CoverArtView(id: coverArtId, size: ArtworkTier.hero.decodePixels, tier: .hero,
                         initialImage: initialImage, contentMode: .fit, reveal: artworkReveal)
                .frame(width: width, height: width)
        }
    }

}

nonisolated struct FadedArtworkLayoutAnchors {
    var title: Anchor<CGRect>? = nil
    var information: Anchor<CGRect>? = nil
    var details: Anchor<CGRect>? = nil
}

struct FadedArtworkLayoutKey: PreferenceKey {
    nonisolated static var defaultValue: FadedArtworkLayoutAnchors { .init() }
    nonisolated static func reduce(value: inout FadedArtworkLayoutAnchors, nextValue: () -> FadedArtworkLayoutAnchors) {
        let next = nextValue()
        value.title = next.title ?? value.title
        value.information = next.information ?? value.information
        value.details = next.details ?? value.details
    }
}
