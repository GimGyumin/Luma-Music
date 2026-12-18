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

// MARK: - Scrubber

struct ScrubberView: View {
    let playerState: PlayerState
    let playerService: (any PlayerServiceProtocol)?
    let contentColor: Color
    let secondaryContentColor: Color
    var phoneLandscape: Bool = false
    var refinedLandscape: Bool = false
    var immersivePortrait: Bool = false
    /// Wide player keeps the thinner scrubber and small position knob.
    var widePlayer: Bool = false
    var iPadPlayer: Bool = false
    var seekEnabled = true
    /// Artwork-aware resting and pressed colours for the track and time labels.
    var sliderPalette: ImmersiveSliderPalette? = nil
    /// Lyric/queue transitions reset any interrupted seek visual so one surface
    /// cannot leave the other with a pressed-looking bar.
    var playerSurface: PlayerSurface? = nil

    /// Finger is on the bar.
    @State private var isScrubbing = false
    /// The finger has lifted but the player has not finished the requested seek yet.
    @State private var isAwaitingSeek = false
    /// Position drawn while scrubbing or awaiting the seek.
    @State private var scrubPosition: TimeInterval = 0
    /// Bumped for every seek and track change; a seek only clears `isAwaitingSeek` if it is still current.
    @State private var seekToken = 0
    @State private var seekTask: Task<Void, Never>?
    /// Track that was playing when the drag began; a release after a song change is dropped.
    @State private var scrubbedTrackID: String?

    /// Falls back to the track's own length (or 1s) until the player reports a duration.
    private var scrubDuration: TimeInterval {
        if playerState.duration > 0 { return playerState.duration }
        return playerState.currentTrack?.duration ?? 1
    }

    private var holdsLocalPosition: Bool {
        isScrubbing || isAwaitingSeek
    }

    private var shownPosition: TimeInterval {
        if holdsLocalPosition { return scrubPosition }
        return playerState.pendingSeekPosition ?? playerState.position
    }

    private var scrubBinding: Binding<TimeInterval> {
        Binding(
            get: { shownPosition },
            set: { scrubPosition = $0 }
        )
    }

    var body: some View {
        let canSeek = seekEnabled && playerState.currentTrack != nil
        // Music leaves more air between the bar and its time labels.
        VStack(spacing: immersivePortrait ? 4 : 0) {
            ProgressSlider(
                value: scrubBinding,
                total: scrubDuration,
                onEditingChanged: { began in handleScrubEditing(began) },
                trackColor: sliderPalette?.track
                    ?? contentColor.opacity(iPadPlayer ? 0.32 : (refinedLandscape ? 0.29 : 0.22)),
                pressedTrackColor: sliderPalette?.pressedTrack,
                fillColor: sliderPalette?.normalFill ?? contentColor.opacity(0.95),
                pressedFillColor: sliderPalette?.pressedFill,
                height: refinedLandscape ? 25 : (widePlayer ? 20 : (phoneLandscape || immersivePortrait ? 18 : 24)),
                trackHeight: widePlayer && !iPadPlayer ? 4 : 7,
                activeTrackHeight: widePlayer && !iPadPlayer ? 7 : 12,
                isInteracting: holdsLocalPosition,
                showsThumb: widePlayer && !iPadPlayer && canSeek,
                flatFillEnd: refinedLandscape || iPadPlayer,
                interactionResetToken: playerSurface
            )
            .disabled(!canSeek)
            .opacity(canSeek ? 1 : 0.55)

            ScrubberTimeLabels(
                playerState: playerState,
                effectiveDuration: scrubDuration,
                overridePosition: holdsLocalPosition ? scrubPosition : nil,
                color: timeLabelColor,
                qualityColor: iPadPlayer ? .white.opacity(0.88) : refinedLandscape ? secondaryContentColor
                    : (phoneLandscape || widePlayer || immersivePortrait ? ImmersivePlayerInk.quality : contentColor),
                quality: PlaybackQualityPresentation.quality(for: playerState),
                showsRemainingMinus: true,
                compactQualityChip: immersivePortrait || iPadPlayer,
                plainQualityChip: !iPadPlayer && (phoneLandscape || widePlayer),
                qualityChipInteractive: !phoneLandscape || iPadPlayer,
                timeFont: widePlayer || refinedLandscape || immersivePortrait
                    ? .system(size: 13, weight: .medium) : .lumaCaption
            )
            .animation(.easeInOut(duration: 0.18), value: isScrubbing)
        }
        // The rail, fill and times are added to the live background.
        .blendMode(sliderPalette?.blendMode ?? .normal)
        .onChange(of: playerState.currentTrack?.id) { _, _ in
            seekTask?.cancel()
            seekToken &+= 1
            clearScrubVisuals()
            scrubPosition = playerState.position
            // Retain the original gesture's identity until its release is discarded.
        }
        .onChange(of: playerSurface) { _, _ in
            // Switching to lyrics or the queue drops any leftover pressed look.
            // A seek that is already running keeps going.
            clearScrubVisuals()
        }
    }

    /// Time labels brighten with the pressed palette while the finger is down.
    private var timeLabelColor: Color {
        let paletteTime = isScrubbing ? sliderPalette?.pressedTime : sliderPalette?.normalTime
        return paletteTime ?? secondaryContentColor
    }

    private func clearScrubVisuals() {
        isScrubbing = false
        isAwaitingSeek = false
    }

    private func handleScrubEditing(_ began: Bool) {
        guard !began else {
            scrubbedTrackID = playerState.currentTrack?.id
            if !isAwaitingSeek { scrubPosition = playerState.position }
            isScrubbing = true
            return
        }
        isScrubbing = false
        commitScrub()
    }

    /// Sends the released position to the player, unless the stream cannot seek or the
    /// song changed under the finger.
    private func commitScrub() {
        if playerState.isLiveStream { return }
        if let scrubbedTrackID, scrubbedTrackID != playerState.currentTrack?.id { return }
        seekToken &+= 1
        let requestToken = seekToken
        isAwaitingSeek = true
        let destination = max(0, min(scrubPosition, scrubDuration))
        seekTask?.cancel()
        seekTask = Task {
            await playerService?.seek(to: destination)
            if requestToken == seekToken {
                isAwaitingSeek = false
            }
        }
    }
}

struct ScrubberTimeLabels: View {
    let playerState: PlayerState
    let effectiveDuration: TimeInterval
    let overridePosition: TimeInterval?
    let color: Color
    let qualityColor: Color
    var quality: AudioQualityKind? = nil
    var showsRemainingMinus: Bool = false
    var compactQualityChip: Bool = false
    /// Landscape displays the format inline without a detail button.
    var plainQualityChip: Bool = false
    /// The wide player keeps the detail sheet reachable while dropping the pill fill.
    var qualityChipInteractive: Bool = true
    var timeFont: Font = .lumaCaption

    /// The last label stays mounted but invisible, so an open detail card survives a
    /// song change and the row keeps its height.
    @State private var lastQuality: AudioQualityKind?

    private var hasPlayableDuration: Bool {
        playerState.currentTrack != nil && effectiveDuration > 0 && !playerState.isLiveStream
    }

    var body: some View {
        let position = overridePosition ?? playerState.pendingSeekPosition ?? playerState.position
        let mixing = playerState.isMixingTracks && playerState.playbackState == .playing
        HStack(spacing: 8) {
            clockLabel(elapsedText(at: position), alignment: .leading)
            if mixing {
                // Apple Music labels a blend in the same place.
                Text(String(localized: "Mixing", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                    .font(.lumaCaption.weight(.semibold))
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .transition(.opacity)
            } else {
                qualityLabel
            }
            clockLabel(remainingText(at: position), alignment: .trailing)
        }
        // The quality label gives way to "Mixing" and returns when the blend ends.
        .animation(.easeInOut(duration: 0.3), value: mixing)
        .onChange(of: quality, initial: true) { _, latest in
            guard let latest else { return }
            lastQuality = latest
        }
    }

    /// Minutes:seconds rendering shared by both ends of the row.
    private func clockString(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond))
    }

    private func elapsedText(at position: TimeInterval) -> String {
        guard hasPlayableDuration else { return "--:--" }
        return clockString(position)
    }

    private func remainingText(at position: TimeInterval) -> String {
        guard hasPlayableDuration else { return "--:--" }
        let prefix = showsRemainingMinus ? "−" : ""
        return prefix + clockString(max(effectiveDuration - position, 0))
    }

    private func clockLabel(_ text: String, alignment: Alignment) -> some View {
        Text(text)
            .font(timeFont)
            .foregroundStyle(color)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(maxWidth: .infinity, alignment: alignment)
    }

    private var qualityLabel: some View {
        let isShown = quality != nil
        let kind = quality ?? lastQuality ?? .lossless(bitDepth: 16, sampleRate: 44_100, formatLabel: "")
        return AudioQualityLabelView(
            quality: kind,
            foreground: qualityColor,
            interactive: qualityChipInteractive,
            style: kind == .dolbyAtmos && (compactQualityChip || plainQualityChip) ? .scrubberAtmos : .pill,
            compact: compactQualityChip,
            showsChipBackground: !plainQualityChip
        )
        .opacity(isShown ? 1 : 0)
        // Fades in slowly; leaves quickly so it does not linger over the next song.
        .animation(isShown ? .easeIn(duration: 0.7) : .easeOut(duration: 0.15), value: isShown)
        .allowsHitTesting(isShown)
        .accessibilityHidden(!isShown)
    }
}

struct ProgressSlider: View {
    @Binding var value: TimeInterval
    let total: TimeInterval
    let onEditingChanged: (Bool) -> Void
    var trackColor: Color = .white.opacity(0.2)
    var pressedTrackColor: Color? = nil
    var fillColor: Color = .white.opacity(0.95)
    /// Brighter fill while the finger is down. Nil keeps the resting fill.
    var pressedFillColor: Color? = nil
    var height: CGFloat = 32
    var trackHeight: CGFloat = 5
    var activeTrackHeight: CGFloat = 12
    var dragMinimumDistance: CGFloat = 0
    var isInteracting: Bool = false
    /// Small Apple Music–style position knob. The gesture remains on the full
    /// track so the knob does not shrink the touch target.
    var showsThumb: Bool = false
    var flatFillEnd: Bool = false
    /// Changing this value clears a drag that was cancelled by a surface switch.
    var interactionResetToken: AnyHashable? = nil
    /// Volume-style behaviour: pressing only shows the active (thicker) bar — the value never jumps
    /// to the touch point. It moves *relative* to the value the press started from, so a tap (or a
    /// finger wobble while holding) cannot slam the volume. Progress scrubbers keep the default
    /// (touch = seek to that position).
    var ignoresTapForValueChange: Bool = false

    /// Finger travel (points) required before a press-only control starts following the finger.
    private static let valueChangeThreshold: CGFloat = 2

    /// Finger is down on the rail.
    @State private var isPressed = false
    /// Value under the finger during a drag; nil when idle.
    @State private var liveValue: TimeInterval?
    /// Value when the current press began — the anchor for relative (volume-style) dragging.
    @State private var pressAnchor: TimeInterval?

    var body: some View {
        GeometryReader { proxy in
            let railWidth = proxy.size.width
            sliderLayers(railWidth: railWidth, filledWidth: progressWidth(in: railWidth))
                .frame(height: isPressed ? activeTrackHeight : trackHeight)
                .animation(.spring(response: 0.28, dampingFraction: 0.78), value: isPressed)
                .frame(maxHeight: .infinity, alignment: .center)
                .contentShape(.rect)
                .gesture(scrubGesture(railWidth: railWidth))
        }
        .frame(width: nil, height: height)
        .accessibilityLabel(String(localized: "Playback position", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        .accessibilityValue(spokenPosition)
        .accessibilityAdjustableAction { swipe in nudge(swipe) }
        .onChange(of: interactionResetToken) { _, _ in
            endPress()
        }
    }

    private var spokenPosition: String {
        Duration.seconds(value).formatted(.time(pattern: .minuteSecond))
    }

    // MARK: Drawing

    private func sliderLayers(railWidth: CGFloat, filledWidth: CGFloat) -> some View {
        let railInk = isPressed ? (pressedTrackColor ?? trackColor) : trackColor
        let fillInk = isPressed ? (pressedFillColor ?? fillColor) : fillColor
        return ZStack(alignment: .leading) {
            Capsule()
                .fill(railInk)

            fillBar(ink: fillInk, railWidth: railWidth, filledWidth: filledWidth)
                .animation(nil, value: value)

            if showsThumb {
                positionKnob(ink: fillInk, filledWidth: filledWidth)
            }
        }
    }

    @ViewBuilder
    private func fillBar(ink: Color, railWidth: CGFloat, filledWidth: CGFloat) -> some View {
        if flatFillEnd {
            // Square leading edge; the rail-sized capsule clip still rounds the left end.
            Rectangle()
                .fill(ink)
                .frame(width: filledWidth)
                .frame(width: railWidth, alignment: .leading)
                .clipShape(.capsule)
        } else {
            Capsule()
                .fill(ink)
                .frame(width: filledWidth)
        }
    }

    private func positionKnob(ink: Color, filledWidth: CGFloat) -> some View {
        let diameter: CGFloat = isPressed ? 12 : 8
        return Circle()
            .fill(ink)
            .frame(width: diameter, height: diameter)
            .shadow(color: .black.opacity(0.22), radius: 3, y: 1)
            .offset(x: max(0, filledWidth - diameter / 2))
            .animation(.spring(response: 0.24, dampingFraction: 0.8), value: isPressed)
    }

    private func progressWidth(in railWidth: CGFloat) -> CGFloat {
        guard total > 0 else { return .zero }
        let fraction = CGFloat(liveValue ?? value) / CGFloat(total)
        return min(railWidth, max(0, fraction * railWidth))
    }

    // MARK: Interaction

    private func scrubGesture(railWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: dragMinimumDistance)
            .onChanged { drag in
                guard railWidth > 0 else { return }
                beginPressIfNeeded()
                guard let proposed = proposedValue(for: drag, railWidth: railWidth) else { return }
                let clamped = max(0, min(total, proposed))
                liveValue = clamped
                value = clamped
            }
            .onEnded { _ in
                endPress()
                onEditingChanged(false)
            }
    }

    private func beginPressIfNeeded() {
        if isPressed { return }
        isPressed = true
        pressAnchor = value
        onEditingChanged(true)
        HapticFeedback.light.trigger()
    }

    /// New value for the current drag sample, or nil while a press-only control has not
    /// travelled far enough to start moving.
    private func proposedValue(for drag: DragGesture.Value, railWidth: CGFloat) -> TimeInterval? {
        if ignoresTapForValueChange {
            // Relative: travel, not position, decides the new value.
            let travel = drag.translation.width
            guard let anchor = pressAnchor, abs(travel) >= Self.valueChangeThreshold else { return nil }
            return anchor + total * Double(travel / railWidth)
        }
        let fraction = max(0, min(1, drag.location.x / railWidth))
        return total * Double(fraction)
    }

    private func endPress() {
        isPressed = false
        liveValue = nil
        pressAnchor = nil
    }

    /// VoiceOver swipe up/down moves by 5% of the total.
    private func nudge(_ swipe: AccessibilityAdjustmentDirection) {
        let increment = total * 0.05
        let adjusted: TimeInterval
        switch swipe {
        case .increment:
            adjusted = min(value + increment, total)
        case .decrement:
            adjusted = max(value - increment, 0)
        @unknown default:
            return
        }
        value = adjusted
        onEditingChanged(false)
    }
}

// MARK: - Playback controls

struct PlaybackControlsView: View {
    let playerState: PlayerState
    let playerService: (any PlayerServiceProtocol)?
    var isPlaybackAvailable: Bool = true
    let contentColor: Color
    let secondaryContentColor: Color
    var showsShuffleRepeat: Bool = false
    var compactLayout: Bool = false
    var spreadsTransport: Bool = false
    /// Wide iPad / desktop player: slightly larger primary glyphs and a wider
    /// shuffle–transport–repeat rhythm under the album column.
    var widePlayer: Bool = false
    var iPadPlayer: Bool = false
    /// Phone portrait Music.app rhythm: tighter row, slightly smaller glyphs,
    /// while keeping the 64/88pt hit targets.
    var phonePortraitControls: Bool = false
    /// Landscape Now Playing: a 56pt transport row with Apple Music's larger
    /// spacing, using the same playback-engine actions as every other surface.
    var phoneLandscape: Bool = false
    var refinedLandscape: Bool = false

    private enum SkipDirection {
        case previous, next
    }

    @State private var previousTaps = 0
    @State private var nextTaps = 0

    private var previousNextIconSize: CGFloat {
        if iPadPlayer { return 30 }
        if refinedLandscape { return 29 }
        if compactLayout { return 32 }
        if widePlayer { return 38 }
        if phonePortraitControls && spreadsTransport { return ImmersivePlayerMetrics.transportSkipGlyph }
        return phonePortraitControls ? 30 : 36
    }

    private var playIconSize: CGFloat {
        if iPadPlayer { return 42 }
        if refinedLandscape && playerState.playbackState.controlAppearance == .pause { return 46.5 }
        if compactLayout { return 40 }
        if widePlayer { return 46 }
        return phonePortraitControls ? ImmersivePlayerMetrics.transportPlayGlyph : 44
    }

    private var controlsSpacing: CGFloat {
        if iPadPlayer { return 4 }
        if compactLayout { return 12 }
        if showsShuffleRepeat { return widePlayer ? LumaSpacing.xxl : LumaSpacing.xl }
        return phonePortraitControls ? LumaSpacing.xxl : LumaSpacing.xxxxl
    }

    private var skipButtonSize: CGFloat {
        if iPadPlayer { return 44 }
        return phoneLandscape ? 48 : (compactLayout ? 44 : 64)
    }

    private var playButtonSize: CGFloat {
        if iPadPlayer || phoneLandscape { return 56 }
        return compactLayout ? 64 : (showsShuffleRepeat ? 72 : 88)
    }

    private var distributesIPadTransport: Bool { iPadPlayer && showsShuffleRepeat }

    /// Live radio has no queue to move through, so skip, shuffle and repeat are hidden.
    private var offersQueueNavigation: Bool { !playerState.isLiveStream }

    private var hasQueueItems: Bool {
        playerState.currentTrack != nil || !playerState.queue.isEmpty
    }

    private var canSkip: Bool { isPlaybackAvailable && hasQueueItems }

    private var transportMaxWidth: CGFloat? {
        spreadsTransport || distributesIPadTransport ? .infinity : nil
    }

    var body: some View {
        HStack(spacing: controlsSpacing) {
            if showsShuffleRepeat, offersQueueNavigation {
                modeButton(
                    symbolName: "shuffle",
                    isActive: playerState.isShuffled,
                    spokenLabel: String(localized: "Shuffle", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                    edge: .trailing
                ) {
                    Task { await playerService?.toggleShuffle() }
                }
            }

            if offersQueueNavigation {
                skipButton(.previous)
            }

            let playbackAppearance = playerState.playbackState.controlAppearance
            Button {
                HapticFeedback.transport.trigger()
                Task { await playerService?.performPlaybackAction(playbackAppearance) }
            } label: {
                Image(systemName: playbackAppearance.systemImage)
                    .font(.system(size: playIconSize, weight: .semibold, design: .default))
                    .foregroundStyle(Color.white)
                    .contentTransition(.symbolEffect(.replace))
                    .animation(.snappy(duration: 0.22), value: playbackAppearance)
                    .frame(
                        minWidth: playButtonSize,
                        minHeight: playButtonSize
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlayerTransportButtonStyle())
            .disabled(playerState.currentTrack == nil && !playerState.isLiveStream)
            .accessibilityLabel(Text(playbackAppearance == .play ? "Play" : "Pause"))
            .frame(maxWidth: transportMaxWidth)

            if offersQueueNavigation {
                skipButton(.next)
            }

            if showsShuffleRepeat, offersQueueNavigation {
                modeButton(
                    symbolName: playerState.repeatMode.systemImage,
                    isActive: playerState.repeatMode != .off,
                    spokenLabel: String(localized: "Repeat", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                    edge: .leading
                ) {
                    Task { await playerService?.setRepeatMode(playerState.repeatMode.next) }
                }
            }
        }
    }

    /// Previous/next transport button. Dimmed, not hidden, when the queue is empty.
    private func skipButton(_ direction: SkipDirection) -> some View {
        let goesBack = direction == .previous
        let spokenName: LocalizedStringKey = goesBack ? "Skip to previous" : "Skip to next"
        return Button {
            performSkip(direction)
        } label: {
            SkipGlyph(goesBack: goesBack, taps: goesBack ? previousTaps : nextTaps)
                .font(.system(size: previousNextIconSize, weight: .semibold, design: .default))
                .foregroundStyle(refinedLandscape ? contentColor : Color.white)
                .opacity(hasQueueItems ? 1 : 0.38)
                .frame(width: skipButtonSize, height: skipButtonSize)
        }
        .buttonStyle(PlayerTransportButtonStyle())
        .disabled(!canSkip)
        .accessibilityLabel(spokenName)
        .frame(maxWidth: transportMaxWidth)
    }

    private func performSkip(_ direction: SkipDirection) {
        HapticFeedback.transport.trigger()
        if direction == .previous { previousTaps += 1 } else { nextTaps += 1 }
        Task {
            guard let playerService else { return }
            if direction == .previous {
                try? await playerService.skipToPrevious()
            } else {
                try? await playerService.skipToNext()
            }
        }
    }

    /// Shuffle or repeat toggle at the outer ends of the row. Invisible (but laid out)
    /// when there is nothing queued.
    private func modeButton(
        symbolName: String,
        isActive: Bool,
        spokenLabel: String,
        edge: Alignment,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            HapticFeedback.light.trigger()
            action()
        } label: {
            Image(systemName: symbolName)
                .font((iPadPlayer ? Font.body : .title3).weight(.semibold))
                .foregroundStyle(isActive ? Color.lumaAccent : secondaryContentColor)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.borderless)
        .disabled(!canSkip)
        .opacity(hasQueueItems ? 1 : 0)
        .accessibilityLabel(spokenLabel)
        .frame(maxWidth: distributesIPadTransport ? .infinity : nil,
               alignment: distributesIPadTransport ? edge : .center)
    }
}
