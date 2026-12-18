// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Combine
import SwiftUI
import SwiftData
import SwiftSonic
import OSLog

import AVKit
import AVFoundation

// MARK: - Bottom toolbar

struct PlayerPanelButton<Glyph: View>: View {
    enum Panel {
        case lyrics, queue

        var title: String.LocalizationValue { self == .lyrics ? "Lyrics" : "Queue" }

        func symbol(isSelected: Bool) -> String {
            switch self {
            case .lyrics: isSelected ? "quote.bubble.fill" : "quote.bubble"
            case .queue: "list.bullet"
            }
        }
    }

    let panel: Panel
    var isSelected = false
    var isEnabled = true
    let action: () -> Void
    @ViewBuilder let glyph: (String) -> Glyph

    var body: some View {
        Button {
            action()
        } label: {
            glyph(panel.symbol(isSelected: isSelected))
        }
        .buttonStyle(.borderless)
        .disabled(!isEnabled)
        .accessibilityLabel(String(localized: panel.title, bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct BottomToolbar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var surface: PlayerSurface
    let isLiveStream: Bool
    var lyricsEnabled: Bool = true
    var lyricsViewModel: LyricsViewModel?
    var translateEnabled: Bool = false
    let contentColor: Color
    let secondaryContentColor: Color
    let playerState: PlayerState
    var spreadToEdges: Bool = false
    var showsRouteName: Bool = true
    var routeNameAlongsideIcon = false
    var phoneLandscape: Bool = false
    var refinedLandscape: Bool = false
    var phonePortrait: Bool = false
    /// Shared with the progress and volume sliders.
    var controlPalette: ImmersiveSliderPalette? = nil
    var animatesPortraitLayers = false
    /// Landscape matches Music's generic AirPlay glyph instead of the current
    /// route's device glyph. The button still opens the real route picker.
    var prefersAirPlayGlyph: Bool = false

    private var glyphColor: Color {
        if let palette = controlPalette {
            return palette.icon
        }
        return secondaryContentColor
    }

    /// Music keeps the selected route glyph a touch brighter than the other
    /// footer glyphs.
    private var routeGlyphColor: Color {
        controlPalette?.routeIcon ?? secondaryContentColor
    }

    private var activeGlyphColor: Color {
        if spreadToEdges, !routeNameAlongsideIcon { return .white.opacity(0.92) }
        return .black.opacity(0.72)
    }

    /// With the shared palette an active glyph is cut out of its disc, so it
    /// shows the background itself.
    private var cutsOutActiveGlyph: Bool {
        controlPalette != nil && !(spreadToEdges && !routeNameAlongsideIcon)
    }

    private var activeFillColor: Color {
        if let palette = controlPalette {
            return palette.activeControlFill
        }
        return .white.opacity(routeNameAlongsideIcon ? 0.58 : (phoneLandscape ? 0.92 : 0.68))
    }

    /// Live streams have no lyrics or queue, so their panel buttons stay hidden.
    private var showsPanelButtons: Bool {
        !isLiveStream
    }

    var body: some View {
        HStack(spacing: spreadToEdges ? LumaSpacing.m : 0) {
            if phoneLandscape {
                lyricsButton
                Spacer(minLength: 0)
                AudioOutputRouteButton(
                    glyphTint: routeGlyphColor,
                    showsRouteName: showsRouteName,
                    showsHeadphones: true,
                    prefersAirPlayGlyph: prefersAirPlayGlyph,
                    landscapeStyle: refinedLandscape
                )
                Spacer(minLength: 0)
                queueButton
            } else if spreadToEdges {
                AudioOutputRouteButton(glyphTint: routeGlyphColor, showsRouteName: showsRouteName,
                                       portraitStyle: phonePortrait, nameAlongsideIcon: routeNameAlongsideIcon)
                    .accessibilityLabel(String(localized: "Audio output", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                Spacer(minLength: 0)
                lyricsButton
                translateButton
                queueButton
            } else {
                lyricsButton
                    .frame(maxWidth: .infinity)
                if translateEnabled {
                    translateButton
                        .frame(maxWidth: .infinity)
                }
                AudioOutputRouteButton(glyphTint: routeGlyphColor, showsRouteName: showsRouteName, portraitStyle: phonePortrait)
                    .accessibilityLabel(String(localized: "Audio output", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                    .frame(maxWidth: .infinity)
                queueButton
                    .frame(maxWidth: .infinity)
            }
        }
        .blendMode(controlPalette?.blendMode ?? .normal)
    }

    @ViewBuilder
    private var lyricsButton: some View {
        if showsPanelButtons {
            PlayerPanelButton(panel: .lyrics, isSelected: surface == .lyrics, isEnabled: lyricsEnabled) {
                select(.lyrics)
            } glyph: { symbol in
                toolbarGlyph(symbol, isActive: surface == .lyrics)
                    .opacity(lyricsEnabled ? 1 : 0.35)
            }
        }
    }

    @ViewBuilder
    private var translateButton: some View {
        if translateEnabled, let lyricsViewModel {
            LumaLyricsTranslateButton(
                lyricsViewModel: lyricsViewModel,
                contentColor: glyphColor,
                buttonSize: 44,
                iconSize: 15
            )
        }
    }

    @ViewBuilder
    private var queueButton: some View {
        if showsPanelButtons {
            PlayerPanelButton(panel: .queue, isSelected: surface == .queue) {
                select(.queue)
            } glyph: { symbol in
                toolbarGlyph(symbol, isActive: surface == .queue)
                .overlay(alignment: .topTrailing) {
                    queueModeBadgeMark
                }
                .animation(reduceMotion ? nil : LumaAnimation.interactive, value: playerState.queueModeBadge)
            }
        }
    }

    /// Small shuffle/repeat mark pinned to the queue glyph's corner. With the
    /// shared palette it is punched out of its disc like the active glyphs.
    @ViewBuilder
    private var queueModeBadgeMark: some View {
        if let badgeSymbol = playerState.queueModeBadge {
            let usesPalette = controlPalette != nil
            Image(systemName: badgeSymbol)
                .font(.system(size: 10, weight: .bold, design: .default))
                .foregroundStyle(usesPalette ? .black : glyphColor)
                .blendMode(usesPalette ? .destinationOut : .normal)
                .padding(2)
                .background(controlPalette?.activeControlFill ?? contentColor.opacity(0.92), in: Circle())
                .compositingGroup()
                .offset(CGSize(width: 6, height: -6))
                .transition(AnyTransition.scale.combined(with: AnyTransition.opacity))
        }
    }

    private func select(_ destination: PlayerSurface) {
        withAnimation(animatesPortraitLayers || reduceMotion ? nil : LumaAnimation.surface) {
            surface = surface == destination ? .player : destination
        }
    }

    private func toolbarGlyph(_ symbolName: String, isActive: Bool) -> some View {
        Image(systemName: symbolName)
            .font(phonePortrait ? .system(size: ImmersivePlayerMetrics.footerGlyph) : .title3)
            .foregroundStyle(isActive ? (cutsOutActiveGlyph ? .black : activeGlyphColor) : glyphColor)
            .blendMode(isActive && cutsOutActiveGlyph ? .destinationOut : .normal)
            .frame(width: phoneLandscape ? 44 : ImmersivePlayerMetrics.footerHeight,
                   height: phoneLandscape ? 44 : ImmersivePlayerMetrics.footerHeight)
            .background {
                if isActive {
                    if phonePortrait {
                        Circle()
                            .fill(activeFillColor)
                            .frame(width: ImmersivePlayerMetrics.footerSelectionDiameter,
                                   height: ImmersivePlayerMetrics.footerSelectionDiameter)
                    } else {
                        Circle()
                            .fill(activeFillColor.opacity(spreadToEdges && !routeNameAlongsideIcon ? 0.30 : 1))
                            .frame(width: phoneLandscape || routeNameAlongsideIcon ? 38 : 44,
                                   height: phoneLandscape || routeNameAlongsideIcon ? 38 : 44)
                    }
                } else if spreadToEdges, !routeNameAlongsideIcon {
                    // Music.app keeps both lyric/queue controls in quiet glass
                    // circles instead of showing only the selected surface.
                    Circle()
                        .fill(Color.white.opacity(0.10))
                        .frame(width: 44, height: 44)
                }
            }
            // The compositing group confines the destination-out cut to this disc.
            .compositingGroup()
            .contentShape(.circle)
            .animation(animatesPortraitLayers
                ? (reduceMotion ? PortraitPlayerSurfaceMotion.reduced : PortraitPlayerSurfaceMotion.selection)
                : (reduceMotion ? nil : LumaAnimation.interactive), value: isActive)
    }
}

private struct AudioOutputRouteButton: View {
    var glyphTint: Color = .white.opacity(0.7)
    var showsRouteName: Bool = true
    var showsHeadphones: Bool = false
    var prefersAirPlayGlyph: Bool = false
    var portraitStyle = false
    var landscapeStyle = false
    var nameAlongsideIcon = false
    @State private var routeName = ""
    @State private var routeSymbol = "airplayaudio"

    private var visibleRouteName: String {
        routeName
    }

    private var deviceSymbol: String {
        // Landscape matches Music's generic AirPlay mark; other surfaces keep
        // reflecting the connected AirPods/headphones/speaker route.
        prefersAirPlayGlyph ? "airplayaudio" : routeSymbol
    }

    var body: some View {
        Group {
            if nameAlongsideIcon {
                HStack(spacing: LumaSpacing.xs) {
                    picker
                    if showsRouteName, !routeName.isEmpty {
                        routeLabel.frame(maxWidth: 152, alignment: .leading)
                    }
                }
            } else {
                picker.overlay(alignment: .bottom) {
                    if showsRouteName, !routeName.isEmpty {
                        routeLabel
                            .frame(width: 116)
                            .offset(y: landscapeStyle ? 18 : (portraitStyle ? 20 : 10))
                    }
                }
            }
        }
        .onAppear { refreshRoutePresentation() }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .receive(on: RunLoop.main)) { _ in
            refreshRoutePresentation()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            refreshRoutePresentation()
        }
        .onReceive(NotificationCenter.default.publisher(for: .lumaRoutePickerDidDismiss)) { _ in
            refreshRoutePresentation()
        }
        .accessibilityLabel(
            routeName.isEmpty
                ? String(localized: "Audio output", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                : routeName
        )
    }

    @ViewBuilder
    private var picker: some View {
        if nameAlongsideIcon {
            NativeRoutePicker(tint: glyphTint)
                .frame(width: 44, height: 44)
        } else {
            NativeRoutePicker(tint: .clear)
                .frame(width: 44, height: 44)
                .overlay {
                    Image(systemName: deviceSymbol)
                        .font(.system(size: 20))
                        .foregroundStyle(glyphTint)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
        }
    }

    private var routeLabel: some View {
        Text(verbatim: visibleRouteName)
            .font(.system(size: portraitStyle || landscapeStyle ? 14 : 12,
                          weight: portraitStyle || landscapeStyle ? .semibold : .regular))
            .foregroundStyle(glyphTint)
            .lineLimit(1)
            .minimumScaleFactor(0.72)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func refreshRoutePresentation() {
        let route = AVAudioSession.sharedInstance().currentRoute
        routeName = RouteSymbol.displayName(for: route)
        routeSymbol = RouteSymbol.symbolName(for: route)
    }
}

/// System AirPlay/route picker. Its delegate reports when the route sheet opens and
/// closes so other views (lyrics, the route label) can react.
private struct NativeRoutePicker: UIViewRepresentable {
    let tint: Color

    func makeUIView(context: Context) -> AVRoutePickerView {
        let routePicker = AVRoutePickerView()
        routePicker.backgroundColor = .clear
        paint(routePicker)
        routePicker.prioritizesVideoDevices = false
        routePicker.delegate = context.coordinator
        return routePicker
    }

    func updateUIView(_ routePicker: AVRoutePickerView, context: Context) {
        paint(routePicker)
        if routePicker.delegate !== context.coordinator {
            routePicker.delegate = context.coordinator
        }
    }

    /// Uses the same colour for the idle and the active glyph.
    private func paint(_ routePicker: AVRoutePickerView) {
        let resolvedTint = UIColor(tint)
        routePicker.tintColor = resolvedTint
        routePicker.activeTintColor = resolvedTint
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, AVRoutePickerViewDelegate {
        func routePickerViewWillBeginPresentingRoutes(_ routePickerView: AVRoutePickerView) {
            NotificationCenter.default.post(name: .lumaRoutePickerWillPresent, object: nil)
        }

        func routePickerViewDidEndPresentingRoutes(_ routePickerView: AVRoutePickerView) {
            NotificationCenter.default.post(name: .lumaRoutePickerDidDismiss, object: nil)
        }
    }
}

private enum RouteSymbol {
    static func displayName(for route: AVAudioSessionRouteDescription) -> String {
        guard let output = preferredOutput(for: route) else {
            return String(localized: "Audio output", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        }

        switch output.portType {
        case .builtInSpeaker, .builtInReceiver:
            // The phone's own speaker needs no device label. External routes
            // (AirPods, Bluetooth, AirPlay, USB, CarPlay) show their real name.
            return ""
        default:
            let name = output.portName.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty
                ? String(localized: "Audio output", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                : name
        }
    }

    static func symbolName(for route: AVAudioSessionRouteDescription) -> String {
        guard let output = preferredOutput(for: route) else { return "airplayaudio" }
        let name = output.portName.lowercased()

        switch output.portType {
        case .builtInSpeaker, .builtInReceiver:
            return UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        case .headphones:
            return "headphones"
        case .bluetoothA2DP, .bluetoothLE, .bluetoothHFP:
            if name.contains("airpods max") { return "airpodsmax" }
            if name.contains("airpods pro") { return "airpodspro" }
            if name.contains("airpods 4") { return "airpods.gen4" }
            if name.contains("airpods 3") || name.contains("airpods (3rd") { return "airpods.gen3" }
            if name.contains("airpods") { return "airpods" }
            if name.contains("beats") { return "headphones" }
            return "headphones"
        case .airPlay:
            if name.contains("homepod mini") { return "homepodmini" }
            if name.contains("homepod") { return "homepod" }
            if name.contains("apple tv") || name.contains("appletv") { return "appletv" }
            return "airplayaudio"
        case .carAudio:
            return "car.fill"
        case .usbAudio:
            return "hifispeaker"
        default:
            if name.contains("airpods max") { return "airpodsmax" }
            if name.contains("airpods pro") { return "airpodspro" }
            if name.contains("airpods 4") { return "airpods.gen4" }
            if name.contains("airpods 3") || name.contains("airpods (3rd") { return "airpods.gen3" }
            if name.contains("airpods") { return "airpods" }
            if name.contains("homepod") { return "homepod" }
            if name.contains("beats") || name.contains("headphone") { return "headphones" }
            return "airplayaudio"
        }
    }

    private static func preferredOutput(
        for route: AVAudioSessionRouteDescription
    ) -> AVAudioSessionPortDescription? {
        route.outputs.first(where: {
            $0.portType != .builtInSpeaker && $0.portType != .builtInReceiver
        }) ?? route.outputs.first
    }
}

// MARK: - Volume

struct VolumeSection: View {
    let contentColor: Color
    let secondaryContentColor: Color
    var phoneLandscape: Bool = false
    var refinedLandscape: Bool = false
    var sliderTrackHeight: CGFloat? = nil
    var immersivePortrait: Bool = false
    var sliderPalette: ImmersiveSliderPalette? = nil
    @Environment(\.appContainer) private var container

    private var sliderIconColor: Color {
        sliderPalette?.icon ?? secondaryContentColor
    }

    private var sliderFillColor: Color {
        sliderPalette?.volumeFill ?? contentColor
    }

    /// Decorative speaker mark at either end of the slider; VoiceOver reads the slider itself.
    private func speakerMark(_ symbolName: String, pointSize: CGFloat, slotWidth: CGFloat) -> some View {
        Image(systemName: symbolName)
            .font(.system(size: pointSize, weight: .semibold))
            .foregroundStyle(sliderIconColor)
            .frame(width: slotWidth)
    }

    var body: some View {
        HStack(alignment: .center, spacing: LumaSpacing.s) {
            speakerMark("speaker.fill", pointSize: 14, slotWidth: 18)
                .accessibilityHidden(true)

            SystemVolumeView(
                contentColor: sliderFillColor,
                trackColor: sliderPalette?.volumeTrack,
                fillColor: sliderPalette?.volumeFill,
                pressedFillColor: sliderPalette?.pressedFill,
                sliderHeight: phoneLandscape ? 28 : 36,
                sliderTrackHeight: sliderTrackHeight ?? (phoneLandscape ? 4 : (immersivePortrait ? 7 : 6)),
                sliderActiveTrackHeight: refinedLandscape ? 11 : (phoneLandscape ? 10 : 14),
                flatFillEnd: refinedLandscape || immersivePortrait
            )

            speakerMark("speaker.wave.3.fill", pointSize: 13, slotWidth: 22)
                .padding(.leading, refinedLandscape ? LumaSpacing.xs : 0)
                .accessibilityHidden(true)
        }
        .blendMode(sliderPalette?.blendMode ?? .normal)
    }
}
