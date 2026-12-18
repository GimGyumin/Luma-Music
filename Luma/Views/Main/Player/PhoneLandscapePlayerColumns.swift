// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

struct PhoneLandscapePlayerColumns<Artwork: View, Controls: View>: View {
    var immersiveImage: PlatformImage? = nil
    var fallbackColor: Color = .black
    var refinesImmersiveArtwork = false
    var prefersDarkImmersiveInk = false
    var immersiveSafeAreaInsets: EdgeInsets? = nil
    @ViewBuilder var artwork: () -> Artwork
    @ViewBuilder var controls: (PhoneLandscapePlayerMetrics) -> Controls

    private struct EdgeSampleRequest: Equatable {
        let imageID: ObjectIdentifier
        let cropAspectRatio: CGFloat?
    }

    @State private var edgeSample: (request: EdgeSampleRequest, colors: LandscapeArtworkEdgeColors?)?

    var body: some View {
        GeometryReader { geometry in
            let metrics = PhoneLandscapePlayerMetrics(size: geometry.size,
                                                       safeAreaInsets: immersiveSafeAreaInsets ?? geometry.safeAreaInsets)
            let refined = refinesImmersiveArtwork && immersiveImage != nil
            let panel = refined ? metrics.immersivePhoneControlsFrame : metrics.controlsFrame
            let immersiveCover = refined
                ? metrics.immersivePhoneArtworkFrame(imageSize: immersiveImage?.size ?? .zero)
                : metrics.immersiveArtworkFrame
            let cover = immersiveImage == nil ? metrics.artworkFrame : immersiveCover
            let request = immersiveImage.flatMap { image in
                cover.width > 0 && cover.height > 0
                    ? EdgeSampleRequest(imageID: ObjectIdentifier(image), cropAspectRatio: refined ? nil : cover.width / cover.height)
                    : nil
            }
            ZStack(alignment: .topLeading) {
                if let request {
                    let colors = edgeSample?.request == request ? edgeSample?.colors : nil
                    Group {
                        if refined {
                            LandscapePlayerBackdrop(colors: colors, base: fallbackColor,
                                                    artworkStart: cover.minX / geometry.size.width,
                                                    artworkEnd: cover.maxX / geometry.size.width,
                                                    controlsStart: panel.minX / geometry.size.width,
                                                    artworkTop: cover.minY / geometry.size.height,
                                                    artworkHeight: cover.height / geometry.size.height,
                                                    prefersDarkInk: prefersDarkImmersiveInk)
                        } else {
                            immersiveBackdrop(cover: cover, controls: panel, width: geometry.size.width, colors: colors)
                        }
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
                artwork().frame(width: cover.width, height: cover.height)
                    .position(x: cover.midX, y: cover.midY)
                controls(metrics).frame(width: panel.width, height: panel.height)
                    .position(x: panel.midX, y: panel.midY)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .task(id: request) {
                guard let request, let immersiveImage else { return }
                let source = immersiveImage.cgImage
                guard let source else { return }
                let cropAspectRatio = request.cropAspectRatio
                let colors = await Task.detached(priority: .utility) {
                    LandscapeArtworkEdgeColors(image: source, cropAspectRatio: cropAspectRatio)
                }.value
                guard !Task.isCancelled else { return }
                edgeSample = (request, colors)
            }
        }
    }

    private func immersiveBackdrop(cover: CGRect, controls: CGRect, width: CGFloat,
                                   colors: LandscapeArtworkEdgeColors?) -> some View {
        let left = colors?.left.map(Color.init(albumRGB:)) ?? fallbackColor
        let right = colors?.right.map(Color.init(albumRGB:)) ?? fallbackColor
        return LinearGradient(stops: [
            .init(color: left, location: 0),
            .init(color: left, location: cover.minX / width),
            .init(color: right, location: cover.maxX / width),
            .init(color: right.blended(with: .black, amount: 0.55), location: min(1, controls.minX / width)),
            .init(color: right.blended(with: .black, amount: 0.68), location: 1)
        ], startPoint: UnitPoint(x: 0, y: 0.5), endPoint: UnitPoint(x: 1, y: 0.5))
        .environment(\.layoutDirection, .leftToRight)
    }
}

struct LandscapePlayerBackdrop: View {
    let colors: LandscapeArtworkEdgeColors?
    let base: Color
    let artworkStart: CGFloat
    let artworkEnd: CGFloat
    let controlsStart: CGFloat
    var artworkTop: CGFloat = 0
    var artworkHeight: CGFloat = 1
    var prefersDarkInk = false

    var body: some View {
        let resolvedBase = base.resolve(in: EnvironmentValues())
        let baseRGB = AlbumThemeRGB(red: Double(resolvedBase.red) * 255, green: Double(resolvedBase.green) * 255,
                                    blue: Double(resolvedBase.blue) * 255)
        let upperLeft = colors?.upperLeft ?? baseRGB
        let lowerLeft = colors?.lowerLeft ?? baseRGB
        let middleLeft = colors?.middleLeft ?? upperLeft.mixed(with: lowerLeft, fraction: 0.5)
        let upperRight = colors?.upperRight ?? baseRGB
        let lowerRight = colors?.lowerRight ?? baseRGB
        let middleRight = colors?.middleRight ?? upperRight.mixed(with: lowerRight, fraction: 0.5)
        let edgeRange = abs(luma(lowerRight) - luma(upperRight))
        let variation = min(1, max(0, (edgeRange - 14) / 132))
        let artworkWidth = artworkEnd - artworkStart
        let settlingPoint = controlsStart + (1 - controlsStart) * 0.20
        let columns: [CGFloat] = [0, artworkEnd, controlsStart, settlingPoint, 1]
        let rows: [CGFloat] = [0, 0.50, 1]
        let rowColors = [
            panelRow(edge: upperRight, leftEdge: upperLeft, localRightEdge: upperRight, neighbor: middleRight,
                     accent: colors?.upperPanelAccent, level: 0.505, brightnessLift: -0.07,
                     contrastLimit: 0.12, hueStrength: 0.16, variation: variation),
            panelRow(edge: upperRight.mixed(with: lowerRight, fraction: 0.52), leftEdge: middleLeft,
                     localRightEdge: middleRight, neighbor: lowerRight, accent: colors?.middlePanelAccent,
                     level: 0.52, brightnessLift: 0.23, contrastLimit: 0.15, hueStrength: 0.18, variation: variation),
            panelRow(edge: lowerRight, leftEdge: lowerLeft, localRightEdge: lowerRight, neighbor: lowerRight,
                     accent: colors?.lowerPanelAccent, level: 0.535, brightnessLift: 0.18,
                     contrastLimit: 0.173, hueStrength: 0.01, variation: variation, seamShade: 0.40)
        ]

        ZStack {
            MeshGradient(width: columns.count, height: rows.count,
                         points: rows.flatMap { y in columns.map { SIMD2(Float($0), Float(y)) } },
                         colors: rowColors.flatMap { $0.map(Color.init(albumRGB:)) })

            let left = [upperLeft, middleLeft, lowerLeft]
            LinearGradient(colors: left.map(Color.init(albumRGB:)), startPoint: .top, endPoint: .bottom)
                .overlay {
                    LinearGradient(colors: left.map { color in
                        let brightness = luma(color)
                        // Preserve a near-white sleeve's edge color through the full leading gutter.
                        let strength = prefersDarkInk ? min(1, max(0, (240 - brightness) / 40))
                            : colors?.leadingProfile?.strength ?? 0
                        return Color(albumRGB: color.mixed(with: .black, fraction: min(0.09, brightness / 1600) * strength))
                    }, startPoint: .top, endPoint: .bottom)
                    .mask {
                        LinearGradient(stops: [
                            .init(color: .black, location: artworkStart),
                            .init(color: .clear, location: artworkStart + artworkWidth * 0.16)
                        ], startPoint: .leading, endPoint: .trailing)
                    }
                }
                .mask {
                    LinearGradient(stops: [
                        .init(color: .black, location: artworkStart + artworkWidth * 0.14),
                        .init(color: .clear, location: artworkStart + artworkWidth * 0.48)
                    ], startPoint: .leading, endPoint: .trailing)
                }
            // Extend only the sampled border. The poster and the video retain their
            // fitted frame and use their own alpha mask above this background.
            if let leading = colors?.leadingProfile, leading.strength > 0 {
                borderGradient(leading, near: artworkStart, far: 0)
                    .mask {
                        LinearGradient(stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black.opacity(0.60), location: artworkStart * 0.45),
                            .init(color: .black, location: artworkStart),
                            .init(color: .black, location: artworkStart + artworkWidth * 0.08),
                            .init(color: .clear, location: artworkStart + artworkWidth * 0.22)
                        ], startPoint: .leading, endPoint: .trailing)
                    }
            }
            if let colors, let left = colors.left, !colors.leadingHighlights.isEmpty {
                LinearGradient(colors: colors.leadingHighlights.map(Color.init(albumRGB:)),
                               startPoint: UnitPoint(x: 0.5, y: artworkTop),
                               endPoint: UnitPoint(x: 0.5, y: artworkTop + artworkHeight))
                    .opacity(0.39 * LandscapeArtworkEdgeColors.chromaWeight(left))
                    .mask {
                        LinearGradient(stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: artworkStart),
                            .init(color: .clear, location: artworkStart + artworkWidth * 0.08)
                        ], startPoint: .leading, endPoint: .trailing)
                    }
            }
            if let trailing = colors?.trailingProfile, trailing.strength > 0 {
                let spread = (1 - artworkEnd) * 0.46
                borderGradient(trailing, near: artworkEnd, far: artworkEnd + spread * 0.23)
                    .mask {
                        LinearGradient(stops: [
                            .init(color: .clear, location: artworkEnd - artworkWidth * 0.20),
                            .init(color: .black, location: artworkEnd - artworkWidth * 0.06),
                            .init(color: .black, location: artworkEnd),
                            .init(color: .black.opacity(0.94), location: artworkEnd + spread * 0.10),
                            .init(color: .black.opacity(0.51), location: artworkEnd + spread * 0.29),
                            .init(color: .black.opacity(0.16), location: artworkEnd + spread * 0.56),
                            .init(color: .clear, location: artworkEnd + spread)
                        ], startPoint: .leading, endPoint: .trailing)
                    }
            }
            if let right = colors?.right, !prefersDarkInk {
                let depth = 0.10 * LandscapeArtworkEdgeColors.chromaWeight(right)
                LinearGradient(stops: [
                    .init(color: .clear, location: artworkEnd - artworkWidth * 0.08),
                    .init(color: .black.opacity(depth), location: artworkEnd),
                    .init(color: .black.opacity(depth * 0.45), location: controlsStart),
                    .init(color: .clear, location: settlingPoint)
                ], startPoint: .leading, endPoint: .trailing)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    private func borderGradient(_ profile: LandscapeArtworkEdgeColors.EdgeProfile,
                                near: CGFloat, far: CGFloat) -> some View {
        let trailing = far > near
        func gradient(_ rows: [AlbumThemeRGB?], highlightReduction: Double) -> LinearGradient {
            let stops = rows.enumerated().map { index, tone in
                let color = tone.map { Color(albumRGB: $0).opacity(1 - highlightReduction * $0.relativeLuminance) }
                return Gradient.Stop(color: color ?? .clear, location: (CGFloat(index) + 0.5) / CGFloat(rows.count))
            }
            return LinearGradient(stops: stops, startPoint: UnitPoint(x: 0.5, y: artworkTop),
                                  endPoint: UnitPoint(x: 0.5, y: artworkTop + artworkHeight))
        }

        // Fine bands follow the edge at the join. Only their broader neighborhood
        // reaches the outer gutter or the controls.
        return ZStack {
            gradient(profile.diffuseRows, highlightReduction: trailing ? 0.85 : 0)
            gradient(profile.rows, highlightReduction: trailing ? 0.50 : 0)
                .mask {
                    LinearGradient(colors: [.black, .clear], startPoint: UnitPoint(x: near, y: 0.5),
                                   endPoint: UnitPoint(x: far, y: 0.5))
                }
        }
        .opacity(profile.strength)
    }

    private func panelRow(edge: AlbumThemeRGB, leftEdge: AlbumThemeRGB, localRightEdge: AlbumThemeRGB,
                          neighbor: AlbumThemeRGB, accent: AlbumThemeRGB?,
                          level: Double, brightnessLift: Double, contrastLimit: Double,
                          hueStrength: Double, variation: Double, seamShade: Double = 0.44) -> [AlbumThemeRGB] {
        let backdrop: AlbumThemeRGB
        if prefersDarkInk {
            backdrop = edge.mixed(with: .white, fraction: 0.64 - level * 0.4)
        } else {
            let brightness = level + brightnessLift * variation + 0.04 * (1 - variation)
            let shade = edge.mixed(with: .black, fraction: 1 - brightness)
            let lift = max(0, (luma(neighbor) * 0.23 - luma(shade)) * variation)
            backdrop = withChroma(shade, from: accent, strength: hueStrength + 0.17 * variation,
                                  luminanceLift: lift, edge: edge)
        }

        // Keep the gradient next to the image close to the local edge. Color
        // then spreads across the near controls before settling into the panel.
        let seamBase = localRightEdge.mixed(with: backdrop, fraction: 0.15 + 0.10 * variation)
        let seam = prefersDarkInk ? seamBase : seamBase.mixed(with: leftEdge.mixed(with: .black, fraction: seamShade),
                                                            fraction: min(1, variation * 2))
        let spillSource = localRightEdge.mixed(with: neighbor, fraction: 0.15 + 0.50 * variation)
        let spill = backdrop.mixed(with: spillSource, fraction: 0.55 - 0.03 * variation)
        let settled = backdrop.mixed(with: spill, fraction: 0.24 - 0.11 * variation)
            .mixed(with: .black, fraction: prefersDarkInk ? 0 : 0.08 * variation)
        if prefersDarkInk {
            return [seam, seam, spill.mixed(with: backdrop, fraction: 0.60), settled, backdrop]
        }
        return [seam, seam, limited(spill, to: max(contrastLimit, 0.15)),
                limited(settled, to: contrastLimit), limited(backdrop, to: contrastLimit)]
    }

    private func luma(_ color: AlbumThemeRGB) -> Double {
        0.2126 * Double(color.red) + 0.7152 * Double(color.green) + 0.0722 * Double(color.blue)
    }

    private func withChroma(_ shade: AlbumThemeRGB, from accent: AlbumThemeRGB?, strength: Double,
                            luminanceLift: Double, edge: AlbumThemeRGB) -> AlbumThemeRGB {
        guard let accent else { return shade.subtracting(-luminanceLift) }
        let edgeChroma = max(edge.red, edge.green, edge.blue) - min(edge.red, edge.green, edge.blue)
        let amount = strength * max(0, 1 - Double(edgeChroma) / 42)
        let accentLuma = luma(accent)
        // Blend the source's hue without importing the accent's brightness.
        func tint(_ channel: Int, with accentChannel: Int) -> Double {
            Double(channel) + luminanceLift + (Double(accentChannel) - accentLuma) * amount
        }
        return AlbumThemeRGB(red: tint(shade.red, with: accent.red), green: tint(shade.green, with: accent.green),
                             blue: tint(shade.blue, with: accent.blue))
    }

    private func limited(_ tone: AlbumThemeRGB, to limit: Double) -> AlbumThemeRGB {
        let fraction = 1 - pow(limit / max(limit, tone.relativeLuminance), 1 / 2.2)
        return tone.mixed(with: .black, fraction: fraction)
    }
}

struct LandscapeArtworkFade: View {
    let fitted: Bool
    var softensBrightEdges = false

    var body: some View {
        let fittedStops: [Gradient.Stop] = [
            .init(color: .clear, location: 0),
            .init(color: .black.opacity(0.10), location: 0.005),
            .init(color: .black.opacity(0.50), location: 0.022),
            .init(color: .black.opacity(0.90), location: 0.043),
            .init(color: .black, location: 0.057),
            .init(color: .black, location: 0.91),
            .init(color: .black.opacity(0.97), location: 0.955),
            .init(color: .black.opacity(0.64), location: 0.977),
            .init(color: .black.opacity(0.13), location: 0.995),
            .init(color: .clear, location: 1)
        ]
        let croppedStops: [Gradient.Stop] = [
            .init(color: .clear, location: 0),
            .init(color: .black, location: 0.05),
            .init(color: .black, location: 0.87),
            .init(color: .clear, location: 1)
        ]
        let stops = fitted && softensBrightEdges ? fittedStops.map { stop in
            // Feather whites farther into the cover so small edge-color differences do not form a line.
            let edge = stop.location <= 0.5 ? 0.0 : 1.0
            return Gradient.Stop(color: stop.color, location: edge + (stop.location - edge) * 1.6)
        } : (fitted ? fittedStops : croppedStops)
        LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing)
            .environment(\.layoutDirection, .leftToRight)
    }
}

struct LandscapePlayerImmersiveArtwork: View {
    let image: PlatformImage
    let motion: MotionArtworkSelection?
    let allowNetwork: Bool
    var fitsArtwork = false
    var softensBrightEdges = false
    @State private var videoSize: CGSize?

    private var sourceImage: Image {
        let artwork = Image(platformImage: image).resizable()
        return fitsArtwork ? artwork.interpolation(.high) : artwork
    }

    var body: some View {
        GeometryReader { geometry in
            let bounds = CGRect(origin: .zero, size: geometry.size)
            let videoFrame = videoSize.map {
                PhoneLandscapePlayerMetrics.fittedArtworkFrame(imageSize: $0, in: bounds)
            } ?? bounds
            ZStack {
                sourceImage
                    .aspectRatio(contentMode: fitsArtwork ? .fit : .fill)
                    .frame(width: bounds.width, height: bounds.height)
                    .opacity(videoSize == nil ? 1 : 0)

                if let motion {
                    MotionArtworkLayer(selection: motion, allowNetwork: allowNetwork,
                                       fitsVideo: fitsArtwork,
                                       onPlaybackStopped: { videoSize = nil },
                                       onPresentationSize: { size in
                                           if fitsArtwork { videoSize = size }
                                       })
                        .frame(width: videoFrame.width, height: videoFrame.height)
                        .position(x: videoFrame.midX, y: videoFrame.midY)
                }
            }
            .clipped()
            .mask {
                LandscapeArtworkFade(fitted: fitsArtwork, softensBrightEdges: softensBrightEdges)
                    .frame(width: videoFrame.width, height: videoFrame.height)
                    .position(x: videoFrame.midX, y: videoFrame.midY)
            }
        }
        .onChange(of: motion) { _, _ in videoSize = nil }
    }
}
