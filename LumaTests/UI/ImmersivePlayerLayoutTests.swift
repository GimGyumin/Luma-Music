// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import CoreGraphics
import ImageIO
import SwiftUI
import SwiftData
import Testing
import UIKit
@testable import Luma

@MainActor
@Suite("Immersive player reference")
struct ImmersivePlayerLayoutTests {
    @Test func measuredReferenceRowsAndInsets() throws {
        let size = CGSize(width: 402, height: 874)
        let image = try render(ImmersivePlayerControlsLayout {
            Color(.sRGB, red: 1, green: 0, blue: 0, opacity: 1)
            Color(.sRGB, red: 0, green: 1, blue: 0, opacity: 1)
            Color.blue; Color.purple; Color.yellow
        }.frame(width: size.width, height: size.height))
        let pixels = try rgba(image)
        let info = bounds(pixels, width: image.width, height: image.height) { $0 > 230 && $1 < 20 && $2 < 20 }
        let seek = bounds(pixels, width: image.width, height: image.height) { $1 > 230 && $0 < 20 && $2 < 20 }
        #expect(abs(info.minX - 32) <= 1)
        #expect(abs(info.minY - 479) <= 2)
        #expect(abs(seek.minX - 32) <= 1)
        #expect(abs(seek.minY - 552) <= 2)
        #expect(info.maxY < seek.minY)
    }

    @Test func smallerPhonesKeepAllControlsSeparate() {
        for size in [CGSize(width: 320, height: 568), CGSize(width: 375, height: 667),
                     CGSize(width: 390, height: 844), CGSize(width: 402, height: 874), CGSize(width: 430, height: 932)] {
            let m = ImmersivePlayerMetrics(size: size, topInset: 59)
            #expect(m.infoTop + 48 < m.scrubberTop)
            #expect(m.scrubberTop + 40 < m.transportCenter - 44)
            #expect(m.transportCenter + 44 < m.volumeCenter - 18)
            #expect(m.volumeCenter + 18 < m.footerCenter - 27)
            #expect(m.footerCenter + 32 < size.height)
        }
    }

    @Test(arguments: [320.0, 375.0, 402.0, 430.0])
    func movingCoverUsesExistingArtworkAndHeaderAnchors(width: Double) {
        let metrics = ImmersivePlayerMetrics(size: CGSize(width: width, height: width * 2.17), topInset: 62, bottomInset: 34)
        let standard = metrics.coverFrame(for: .player, immersive: false, playing: true)
        let paused = metrics.coverFrame(for: .player, immersive: false, playing: false)
        let immersive = metrics.coverFrame(for: .player, immersive: true, playing: true)
        let queue = metrics.coverFrame(for: .queue, immersive: true, playing: true)
        let lyrics = metrics.coverFrame(for: .lyrics, immersive: true, playing: true)
        #expect(standard == metrics.standardArtworkFrame)
        #expect(paused.midX == standard.midX && paused.midY == standard.midY)
        #expect(abs(paused.width / standard.width - PlayerArtworkPlaybackModifier.pausedScale) < 0.001)
        #expect(immersive == CGRect(x: 0, y: 0, width: width, height: width))
        let tall = metrics.coverFrame(for: .player, immersive: true, playing: true, artworkHeightRatio: 4.0 / 3)
        #expect(tall.minY == 0 && abs(tall.height - width * 4 / 3) < 0.001)
        #expect(metrics.coverFrame(for: .queue, immersive: true, playing: true, artworkHeightRatio: 4.0 / 3) == queue)
        #expect(queue.minX == LumaSpacing.xxxl && queue.width == ImmersivePlayerMetrics.panelHeaderSide)
        #expect(queue.minY == metrics.topInset + ImmersivePlayerMetrics.panelTopGap - ImmersivePlayerMetrics.panelHeaderLift)
        #expect(lyrics.minY == metrics.topInset + ImmersivePlayerMetrics.panelTopGap - ImmersivePlayerMetrics.lyricsPanelHeaderLift)
        // Lyrics and queue share one header position: switching panels must not move it.
        #expect(lyrics == queue)
        #expect(metrics.coverFrame(for: .queue, immersive: false, playing: false) == queue)
    }

    @Test(arguments: [false, true])
    func separatedImmersiveCoverPreservesTheRestingSleeve(reduceMotion: Bool) throws {
        let metrics = ImmersivePlayerMetrics(size: CGSize(width: 402, height: 874), topInset: 62, bottomInset: 34)
        let artwork = try makeSleeve(gray: 0.75)
        func plate(showsArtwork: Bool) -> some View {
            ImmersiveNowPlayingBackground(coverArtId: "resting", initialImage: artwork, fallbackColor: .black,
                metrics: metrics, lowerEdgeRGB: 0xBFBFBF, showsArtwork: showsArtwork)
        }
        let before = try rgba(render(plate(showsArtwork: true)))
        let after = try rgba(render(ZStack {
            plate(showsArtwork: false)
            PortraitPlayerMovingCover(coverArtID: "resting", initialImage: artwork, metrics: metrics,
                surface: .player, immersive: true, playing: true, reduceMotion: reduceMotion, lowerEdgeRGB: 0xBFBFBF)
        }))
        #expect(before.count == after.count)
        for x in [30, 201, 371] {
            for y in [30, 69, 79, 92, 240, 390, 430, 460, 510, 810] {
                let i = (y * 402 + x) * 4
                #expect(abs(Int(before[i]) - Int(after[i])) <= 3, "Sleeve pixel at (\(x), \(y))")
            }
        }
    }

    @Test func brightTallArtworkLowersOnlyTheFullBleedSleeve() {
        let size = CGSize(width: 402, height: 874)
        let standard = ImmersivePlayerMetrics(size: size, topInset: 62, bottomInset: 34)
        let bright = ImmersivePlayerMetrics(size: size, topInset: 62, bottomInset: 34, brightArtwork: true)
        let normalSleeve = standard.coverFrame(for: .player, immersive: true, playing: true, artworkHeightRatio: 4.0 / 3)
        let brightSleeve = bright.coverFrame(for: .player, immersive: true, playing: true, artworkHeightRatio: 4.0 / 3)
        #expect(brightSleeve == normalSleeve.offsetBy(dx: 0, dy: LumaSpacing.l))
        #expect(bright.infoTop == standard.infoTop)
        #expect(bright.coverFrame(for: .lyrics, immersive: true, playing: true)
                == standard.coverFrame(for: .lyrics, immersive: true, playing: true))
    }

    @Test func immersiveSleeveLeavesTheSharedBackgroundVisibleBelowTheArtwork() throws {
        let size = CGSize(width: 402, height: 874)
        let metric = ImmersivePlayerMetrics(size: size, topInset: 62)
        let sleeve = try makeSleeve(gray: 0.6)
        let artwork = ImmersiveNowPlayingArtwork(coverArtId: "fixture", initialImage: sleeve, metrics: metric)
            .frame(width: size.width, height: size.height, alignment: .top)
        let base = Color(.sRGB, red: 0.12, green: 0.2, blue: 0.27)
        let image = try render(artwork.background(base))
        let pixels = try rgba(image)
        let backing = try rgba(render(base.frame(width: size.width, height: size.height)))
        for y in [Int(metric.infoTop), 650, 820] {
            let i = (y * image.width + image.width / 2) * 4
            #expect(Array(pixels[i..<(i + 4)]) == Array(backing[i..<(i + 4)]))
        }
        let artworkIndex = (220 * image.width + image.width / 2) * 4
        #expect(pixels[artworkIndex] != backing[artworkIndex])
    }

    @Test func footerKeepsTheSameSlotAcrossAllPortraitSurfaces() throws {
        let state = PlayerState()
        var frames: [CGRect] = []
        for surface in [PlayerSurface.player, .lyrics, .queue] {
            let image = try render(PortraitPlayerFooterLayout(topInset: 62, bottomInset: 34) {
                BottomToolbar(surface: .constant(surface), isLiveStream: false,
                    contentColor: .white, secondaryContentColor: .white, playerState: state, phonePortrait: true)
                    .background(Color(.sRGB, red: 1, green: 0, blue: 0))
            }.frame(width: 402, height: 778).buttonStyle(.plain))
            let pixels = try rgba(image)
            frames.append(bounds(pixels, width: image.width, height: image.height) { $0 > 240 && $1 < 10 && $2 < 10 })
        }
        #expect(frames[0] == frames[1] && frames[1] == frames[2])
        #expect(abs(frames[0].minX - 30) <= 1)
        #expect(abs(frames[0].height - 54) <= 1)
        #expect(abs(frames[0].midY - (min(874 * 0.9105, 874 - 34 - 32) - 62)) <= 1)
    }

    @Test func lowerArtworkHandoffHasNoVisibleScanline() throws {
        let size = CGSize(width: 402, height: 874)
        let metric = ImmersivePlayerMetrics(size: size, topInset: 62)
        for gray in [CGFloat(0.60), CGFloat(1)] {
            let sleeve = try makeSleeve(gray: gray)
            let image = try render(ImmersiveNowPlayingArtwork(coverArtId: "handoff", initialImage: sleeve,
                metrics: metric).frame(width: size.width, height: size.height, alignment: .top)
                .background(Color(white: 0.2)))
            let pixels = try rgba(image)
            let start = Int(size.width * 0.92)
            let end = Int(metric.infoTop + 40)
            for x in [10, 200, 390] {
                for y in (start + 1)..<end {
                    let index = (y * image.width + x) * 4
                    let previous = index - image.width * 4
                    #expect(abs(Int(pixels[index]) - Int(pixels[previous])) <= 6)
                    #expect(pixels[index + 3] == 255)
                }
            }
        }
    }

    @Test func lowerChromeDoesNotMoveWhenPanelExpandsOrChangesSurface() throws {
        let size = CGSize(width: 402, height: 874)
        var chromeBounds: [[CGRect]] = []
        for surface in [PlayerSurface.player, .lyrics, .queue] {
            let image = try render(ImmersivePlayerControlsLayout(topInset: 62, bottomInset: 34,
                expandedPanel: surface == .lyrics) {
                Color.clear
                Color(.sRGB, red: 1, green: 0, blue: 0)
                Color(.sRGB, red: 0, green: 1, blue: 0)
                Color(.sRGB, red: 0, green: 0, blue: 1)
                Color(.sRGB, red: 1, green: 1, blue: 0)
                Color.clear
            }.frame(width: size.width, height: size.height))
            let pixels = try rgba(image)
            chromeBounds.append([
                bounds(pixels, width: image.width, height: image.height) { $0 > 240 && $1 < 10 && $2 < 10 },
                bounds(pixels, width: image.width, height: image.height) { $1 > 240 && $0 < 10 && $2 < 10 },
                bounds(pixels, width: image.width, height: image.height) { $2 > 240 && $0 < 10 && $1 < 10 },
                bounds(pixels, width: image.width, height: image.height) { $0 > 240 && $1 > 240 && $2 < 10 }
            ])
        }
        #expect(chromeBounds[0] == chromeBounds[1] && chromeBounds[1] == chromeBounds[2])
        for size in [CGSize(width: 320, height: 568), CGSize(width: 402, height: 874), CGSize(width: 430, height: 932)] {
            let metrics = ImmersivePlayerMetrics(size: size, topInset: 62, bottomInset: 34)
            // Portrait chrome hides the route-name label; the 44-point control
            // target still clears the home area after matching the reference.
            #expect(metrics.footerCenter + 22 <= size.height - 34 - 8)
            #expect(metrics.volumeCenter + 18 < metrics.footerCenter - 27)
        }
    }

    @Test func hiddenChromeReleasesTheWholeLowerLyricsViewport() throws {
        let image = try render(ImmersivePlayerControlsLayout(topInset: 62, bottomInset: 34, expandedPanel: true) {
            Color.clear; Color.clear; Color.clear; Color.clear; Color.clear
            Color(.sRGB, red: 0, green: 1, blue: 0)
        }.frame(width: 402, height: 874))
        let pixels = try rgba(image)
        let panel = bounds(pixels, width: image.width, height: image.height) { $1 > 230 && $0 < 20 && $2 < 20 }
        #expect(abs(panel.maxY - 874) <= 1)
        #expect(abs(panel.minY - (62 + 34)) <= 1)
    }

    @Test func lyricsPanelLiftRaisesOnlyThePanelHeader() throws {
        func panelBounds(_ lift: CGFloat) throws -> CGRect {
            let image = try render(ImmersivePlayerControlsLayout(
                topInset: 62, bottomInset: 34, panelTopLift: lift
            ) {
                Color.clear; Color.clear; Color.clear; Color.clear; Color.clear
                Color(.sRGB, red: 0, green: 1, blue: 0)
            }.frame(width: 402, height: 874))
            let pixels = try rgba(image)
            return bounds(pixels, width: image.width, height: image.height) { $1 > 230 && $0 < 20 && $2 < 20 }
        }
        let base = try panelBounds(0)
        let lifted = try panelBounds(ImmersivePlayerMetrics.lyricsPanelHeaderLift)
        #expect(abs((base.minY - lifted.minY) - ImmersivePlayerMetrics.lyricsPanelHeaderLift) <= 1)
        #expect(abs(base.maxY - lifted.maxY) <= 1)
        #expect(abs(lifted.minY - (62 + ImmersivePlayerMetrics.panelTopGap
            - ImmersivePlayerMetrics.lyricsPanelHeaderLift)) <= 1)
    }

    @Test func handleHasOneFixedCapsuleAndNoHairlineShadow() throws {
        let image = try render(PlayerDismissHandle(contentColor: .white, action: {})
            .frame(width: 402, height: 60).background(.black))
        let pixels = try rgba(image)
        let grip = bounds(pixels, width: image.width, height: image.height) { $0 > 30 && $1 > 30 && $2 > 30 }
        #expect(abs(grip.width - 60) <= 1 && abs(grip.height - 4) <= 1)
    }

    @Test func sleeveStartsAtTheTopWithoutAColorBand() throws {
        let size = CGSize(width: 402, height: 874)
        let metric = ImmersivePlayerMetrics(size: size, topInset: 62)
        let sleeve = try makeSleeve(gray: 0.75)
        let image = try render(ImmersiveNowPlayingArtwork(coverArtId: "upper", initialImage: sleeve,
            metrics: metric).frame(width: size.width, height: size.height, alignment: .top)
            .background(Color(white: 0.2)))
        let pixels = try rgba(image)
        let control = try rgba(render(Image(platformImage: sleeve).resizable().frame(width: 200, height: 200)))
        let unshadedGray = Int(control[0])
        for y in [0, 6, 25, 62] {
            let index = (y * image.width + image.width / 2) * 4
            #expect(abs(Int(pixels[index]) - unshadedGray) <= 3)
            #expect(pixels[index + 3] == 255)
        }
    }

    @Test(arguments: [0.10, 0.61, 0.63, 0.98])
    func portraitScrubberStaysLighterThanTheShadedArtwork(artworkBrightness: Double) throws {
        // A bright source color can back a shaded, mid-gray player. At two seconds
        // the fill is only a couple of points wide, so the rail must remain visible.
        let backdrop = Color(white: artworkBrightness < 0.2 ? 0.18 : 0.49)
        let palette = ImmersiveSliderPalette.make(background: Color(white: artworkBrightness))
        let state = PlayerState()
        state.duration = 286
        state.position = 2
        let scrubber = ScrubberView(playerState: state, playerService: nil, contentColor: .white,
            secondaryContentColor: ImmersivePlayerInk.timing, immersivePortrait: true, sliderPalette: palette)
        let image = try render(scrubber.frame(width: 338).background(backdrop).environment(\.colorScheme, .dark))
        let pixels = try rgba(image)
        func gray(_ x: Int, _ y: Int) -> Int { Int(pixels[(y * image.width + x) * 4]) }

        let background = gray(169, 2)
        let rail = gray(169, 9)
        let fill = gray(1, 9)
        #expect(rail >= background + 16)
        #expect(fill >= rail + 16)
        #expect(palette.pressedFill.luminance > 0.9)
    }

    @Test func portraitVolumeRailAddsNoHueAndStaysVisibleAtTheFillBoundary() throws {
        let background = Color(.sRGB, red: 0.25, green: 0.31, blue: 0.36)
        let palette = ImmersiveSliderPalette.make(background: background)
        let image = try render(ProgressSlider(value: .constant(0.25), total: 1, onEditingChanged: { _ in },
            trackColor: palette.volumeTrack, fillColor: palette.volumeFill, height: 36,
            trackHeight: 7, flatFillEnd: true).frame(width: 200)
            .blendMode(palette.blendMode).background(background))
        let pixels = try rgba(image)

        func rgb(_ x: Int, _ y: Int) -> (red: Int, green: Int, blue: Int) {
            let index = (y * image.width + x) * 4
            return (Int(pixels[index]), Int(pixels[index + 1]), Int(pixels[index + 2]))
        }

        let outside = rgb(51, 10)
        let rail = rgb(51, 18)
        let edge = rgb(48, 16)
        #expect(rail.green >= outside.green + 25)
        // The ink takes the page's hue, so the rail never turns away from it.
        #expect(rail.blue - rail.red >= outside.blue - outside.red - 2)
        #expect(edge.green >= rail.green + 40)
    }

    @Test func renderReferenceChromeFixture() throws {
        let container = try AppContainer(inMemory: true, engine: FakePlaybackEngine())
        container.serverState.activeServer = ServerSnapshot(from: ServerConfig(
            displayName: "Fixture", baseURL: "https://example.invalid", username: "fixture"))
        let state = PlayerState()
        state.currentTrack = DisplayableSong(id: "fixture", title: "Wanna Be Startin’ Somethin’",
            artist: "Michael Jackson", duration: 363)
        state.position = 77
        state.duration = 363
        let size = CGSize(width: 402, height: 874)
        let metrics = ImmersivePlayerMetrics(size: size, topInset: 62)
        let sleeve = try makeSleeve(gray: 0.6)
        let scene = ImmersivePlayerControlsLayout {
            TrackInfoSection(playerState: state, container: container,
                contentColor: ImmersivePlayerInk.primary, secondaryContentColor: ImmersivePlayerInk.artist,
                glassTint: .clear, layout: .immersivePortrait)
            VStack(spacing: 0) {
                ProgressSlider(value: .constant(77), total: 363, onEditingChanged: { _ in }, height: 18, trackHeight: 7)
                ScrubberTimeLabels(playerState: state, effectiveDuration: 363, overridePosition: nil,
                    color: ImmersivePlayerInk.timing, qualityColor: ImmersivePlayerInk.quality,
                    quality: .lossless(bitDepth: 16, sampleRate: 44100, formatLabel: "FLAC"),
                    showsRemainingMinus: true, compactQualityChip: true)
            }
            PlaybackControlsView(playerState: state, playerService: nil, contentColor: .white,
                secondaryContentColor: ImmersivePlayerInk.controls, spreadsTransport: true, phonePortraitControls: true)
            HStack {
                Image(systemName: "speaker.fill")
                ProgressSlider(value: .constant(0.2), total: 1, onEditingChanged: { _ in }, height: 36, trackHeight: 6)
                Image(systemName: "speaker.wave.3.fill")
            }.font(.system(size: 12)).foregroundStyle(ImmersivePlayerInk.controls)
            HStack {
                Image(systemName: "quote.bubble").frame(maxWidth: .infinity)
                Image(systemName: "airpods").frame(maxWidth: .infinity)
                Image(systemName: "list.bullet").frame(maxWidth: .infinity)
            }.font(.system(size: 20)).foregroundStyle(ImmersivePlayerInk.controls)
        }
        .foregroundStyle(.white)
        .frame(width: size.width, height: size.height)
        .background(alignment: .top) {
            ImmersiveNowPlayingArtwork(coverArtId: "fixture", initialImage: sleeve, metrics: metrics)
        }
        .background(Color(white: 0.2))
        .environment(\.colorScheme, .dark)
        .buttonStyle(.plain)
        .environment(container.artworkImageCache)
        .environment(\.appContainer, container)
        .modelContainer(container.modelContainer)
        try save(try render(scene), name: "luma-1029-immersive-layout.png")
    }

    @Test func renderQueueReferenceComponents() throws {
        let container = try AppContainer(inMemory: true, engine: FakePlaybackEngine())
        let state = PlayerState()
        state.currentTrack = DisplayableSong(id: "fixture", title: "Wanna Be Startin’ Somethin’",
            artist: "Michael Jackson", albumName: "Thriller", duration: 363)
        state.duration = 363; state.position = 40; state.isSeekable = true
        let titles = ["Baby Be Mine", "The Girl Is Mine", "Thriller", "Beat It", "Billie Jean"]
        let size = CGSize(width: 402, height: 874)
        let scene = ImmersivePlayerControlsLayout(topInset: 62, bottomInset: 34, panelBottomSpacing: 0) {
            Color.clear.allowsHitTesting(false)
            ScrubberView(playerState: state, playerService: nil, contentColor: .white,
                secondaryContentColor: ImmersivePlayerInk.timing, immersivePortrait: true)
            PlaybackControlsView(playerState: state, playerService: nil, contentColor: .white,
                secondaryContentColor: ImmersivePlayerInk.controls, spreadsTransport: true, phonePortraitControls: true)
            HStack {
                Image(systemName: "speaker.fill")
                ProgressSlider(value: .constant(0.3), total: 1, onEditingChanged: { _ in }, height: 36, trackHeight: 6)
                Image(systemName: "speaker.wave.3.fill")
            }.font(.system(size: 12)).foregroundStyle(ImmersivePlayerInk.controls)
            HStack {
                Image(systemName: "quote.bubble").frame(maxWidth: .infinity)
                Image(systemName: "headphones").frame(maxWidth: .infinity)
                Image(systemName: "list.bullet").frame(width: 38, height: 38)
                    .foregroundStyle(.black.opacity(0.72)).background(.white.opacity(0.68), in: Circle())
                    .frame(maxWidth: .infinity)
            }.font(.system(size: 20)).foregroundStyle(ImmersivePlayerInk.controls)
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Rectangle().fill(.white.opacity(0.18)).frame(width: 72, height: 72).clipShape(.rect(cornerRadius: 8))
                    TrackInfoSection(playerState: state, container: container, contentColor: .white,
                        secondaryContentColor: ImmersivePlayerInk.artist, glassTint: .clear,
                        layout: .lyricsHeader, showsCoverThumbnail: false)
                }.padding(.leading, 32).padding(.trailing, 26).frame(height: 72)
                HStack(spacing: 13) {
                    ForEach(["shuffle", "repeat", "infinity", "circle.circle"], id: \.self) { symbol in
                        PlayerQueueModeButton(systemImage: symbol, isActive: symbol == "infinity", label: LocalizedStringKey(symbol),
                            compact: true, contentColor: .white, secondaryContentColor: .white.opacity(0.7), action: {})
                    }
                }.padding(.horizontal, 32).padding(.top, 12)
                VStack(alignment: .leading, spacing: 2) {
                    Text("계속 재생").font(.system(size: 18, weight: .semibold))
                    Text("제공: Thriller").font(.system(size: 15)).foregroundStyle(.white.opacity(0.6))
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 32).padding(.top, 17).padding(.bottom, 12)
                VStack(spacing: 0) {
                    ForEach(titles, id: \.self) { title in
                        QueueRow(song: DisplayableSong(id: title, title: title, artist: "Michael Jackson"),
                            isCurrent: false, contentColor: .white, secondaryContentColor: ImmersivePlayerInk.artist,
                            loadArtwork: false, compactPhoneLayout: true, onPlay: {})
                            .padding(.horizontal, 32).padding(.top, 6).padding(.bottom, 7)
                    }
                }
                Spacer(minLength: 0)
            }.clipped()
        }
        .frame(width: size.width, height: size.height).background(Color(white: 0.18))
        .foregroundStyle(.white).environment(\.colorScheme, .dark)
        .environment(container.artworkImageCache).environment(\.appContainer, container)
        .modelContainer(container.modelContainer)
        try save(try render(scene), name: "luma-queue-reference-components.png")
    }

    private func makeSleeve(gray: CGFloat) throws -> PlatformImage {
        let context = try #require(CGContext(data: nil, width: 200, height: 200, bitsPerComponent: 8,
            bytesPerRow: 800, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: gray, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        context.setFillColor(CGColor(red: 0.1, green: 0.2, blue: 1, alpha: 1))
        context.fillEllipse(in: CGRect(x: 90, y: 70, width: 80, height: 90))
        let image = try #require(context.makeImage())
        return UIImage(cgImage: image)
    }

    private func render<V: View>(_ view: V) throws -> CGImage {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        return try #require(renderer.cgImage)
    }

    private func rgba(_ image: CGImage) throws -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return pixels
    }

    private func bounds(_ pixels: [UInt8], width: Int, height: Int, matches: (UInt8, UInt8, UInt8) -> Bool) -> CGRect {
        var result = CGRect.null
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                if matches(pixels[i], pixels[i + 1], pixels[i + 2]) { result = result.union(CGRect(x: x, y: y, width: 1, height: 1)) }
            }
        }
        return result
    }

    private func save(_ image: CGImage, name: String) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
    }
}
