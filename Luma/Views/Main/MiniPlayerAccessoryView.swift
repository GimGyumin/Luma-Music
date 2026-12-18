// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic

struct MiniPlayerAccessoryView: View {
    @Binding var showingFullPlayer: Bool
    /// Opens the full player already on the lyrics panel (iPad floating bar).
    var onOpenLyrics: (() -> Void)? = nil
    /// Opens the full player already on the queue panel (iPad floating bar).
    var onOpenQueue: (() -> Void)? = nil
    var usesSystemAccessory = false
    @Environment(\.appContainer) private var container
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    /// What one pass over the bar needs to know about the current item, resolved once
    /// and handed to every layout.
    private struct NowPlaying {
        let state: PlayerState
        let coverArtId: String
        let title: String
        let artist: String?
        let appearance: PlaybackControlAppearance
        let isAvailable: Bool
        let isLiveStream: Bool
    }

    /// Minimum tap target for the iPhone bar's buttons.
    private static let hitTarget: CGFloat = 44
    /// Icon frame for the iPad bar's trailing menu, lyrics and queue buttons.
    private static let padIconSide: CGFloat = 32

    // System semantic colours, so the accessory's own appearance and contrast settings apply.
    private var primaryInk: Color { .primary }
    private var secondaryInk: Color { .secondary }
    /// The inner display of iPhone Duo gets the same bar, so its buttons keep 44 pt.
    private var usesIPadLayout: Bool {
        LumaDashboardLayout.usesRegularCanvas(horizontal: sizeClass, vertical: verticalSizeClass)
    }

    /// The system tab accessory supplies its own chrome; otherwise the bar draws a capsule.
    private var drawsOwnBackground: Bool { !usesSystemAccessory }

    @ViewBuilder
    private var miniPlayerSurface: some View {
        if drawsOwnBackground {
            Capsule()
                .fill(.regularMaterial)
                .allowsHitTesting(false)
        }
    }

    /// True for a queued song or a playing radio station.
    private var hasTrack: Bool {
        guard let state = container?.playerState else { return false }
        return state.currentTrack != nil || state.isLiveStream
    }

    private var isServerOnline: Bool {
        container?.serverState.isOnline == true
    }

    /// Apple Music–style wide floating capsule (iPad regular / large width).
    private var usesPadFloatingBar: Bool {
        sizeClass == .regular
    }

    var body: some View {
        if let state = container?.playerState {
            Group {
                if #available(macOS 26.0, iOS 26.0, *), usesSystemAccessory {
                    AccessoryPlacementReader { placedInline in
                        playerContent(state, isInline: placedInline)
                    }
                } else {
                    playerContent(state, isInline: false)
                }
            }
        }
    }

    private func nowPlaying(from state: PlayerState) -> NowPlaying {
        let live = state.isLiveStream
        let artworkID: String
        if live {
            artworkID = state.currentRadio?.coverArt ?? ""
        } else {
            artworkID = container?.playbackCoverId(for: state.currentTrack)
                ?? state.currentTrack?.effectiveCoverArtId ?? ""
        }

        let shownTitle: String
        let shownArtist: String?
        if !hasTrack {
            shownTitle = String(localized: "Not Playing", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
            shownArtist = nil
        } else if live {
            shownTitle = state.currentRadio?.name ?? ""
            shownArtist = String(localized: "Live Radio", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        } else {
            shownTitle = state.currentTrack?.shownTitle ?? ""
            shownArtist = state.currentTrack?.shownArtist
        }

        return NowPlaying(
            state: state,
            coverArtId: artworkID,
            title: shownTitle,
            artist: shownArtist,
            appearance: state.playbackState.controlAppearance,
            isAvailable: hasTrack && state.isPlaybackAvailable,
            isLiveStream: live
        )
    }

    @ViewBuilder
    private func playerContent(_ state: PlayerState, isInline: Bool) -> some View {
        let item = nowPlaying(from: state)

        Group {
            if isInline {
                inlineBar(item)
            } else if usesPadFloatingBar {
                padFloatingBar(item)
            } else if !usesSystemAccessory {
                legacyFloatingBar(item)
            } else {
                expandedBar(item)
            }
        }
        .modifier(MiniPlayerTapOpenModifier(
            isEnabled: isInline || !usesPadFloatingBar,
            open: { showingFullPlayer = true }
        ))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("luma.mini-player")
        .accessibilityLabel(spokenSummary(of: item))
        .accessibilityHint(String(localized: "Opens full player", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        .accessibilityAddTraits([.isButton])
        .accessibilityAction(named: String(localized: "Open player", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)) {
            openFullPlayer()
        }
    }

    /// "Now Playing, title, artist" when something is loaded; the bare title otherwise.
    private func spokenSummary(of item: NowPlaying) -> String {
        guard hasTrack, let artist = item.artist else { return item.title }
        let heading = String(localized: "Now Playing", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        return "\(heading), \(item.title), \(artist)"
    }

    // MARK: - Actions

    private func openFullPlayer() {
        showingFullPlayer = true
    }

    private func openLyricsPanel() {
        if let onOpenLyrics { onOpenLyrics() } else { openFullPlayer() }
    }

    private func openQueuePanel() {
        if let onOpenQueue { onOpenQueue() } else { openFullPlayer() }
    }

    /// Moves through the queue without feedback; swipes call this directly.
    private func moveInQueue(forward: Bool) {
        Task {
            guard let player = container?.playerService else { return }
            if forward {
                try? await player.skipToNext()
            } else {
                try? await player.skipToPrevious()
            }
        }
    }

    /// Button variant of `moveInQueue(forward:)` with the transport haptic.
    private func skip(forward: Bool) {
        HapticFeedback.transport.trigger()
        moveInQueue(forward: forward)
    }

    private func togglePlayback(_ appearance: PlaybackControlAppearance) {
        HapticFeedback.transport.trigger()
        Task { await container?.playerService.performPlaybackAction(appearance) }
    }

    private func toggleFavorite(songID: String) {
        Task {
            guard let favorites = container?.favoritesService else { return }
            if favorites.isFavorite(itemType: .song, itemId: songID) {
                try? await favorites.unstar(itemType: .song, itemId: songID)
            } else {
                try? await favorites.star(itemType: .song, itemId: songID)
            }
        }
    }

    private func canSwipeToSkip(_ item: NowPlaying) -> Bool {
        item.isAvailable && !item.isLiveStream && hasTrack
    }

    /// Horizontal swipe on the title block skips tracks; the compact pill uses shorter distances.
    private func queueSwipe(for state: PlayerState, enabled: Bool, compact: Bool) -> TrackTextSwipeTransition {
        TrackTextSwipeTransition(
            playerState: state,
            enabled: enabled,
            onNext: { moveInQueue(forward: true) },
            onPrevious: { moveInQueue(forward: false) },
            commitDistance: compact ? 34 : 44,
            predictedDistance: compact ? 80 : 100,
            maxOffset: compact ? 64 : 90,
            resistance: 0.6
        )
    }

    private func playPauseLabel(_ appearance: PlaybackControlAppearance) -> String {
        appearance == .play
            ? String(localized: "Play", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
            : String(localized: "Pause", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }

    private func spokenPlaybackState(_ appearance: PlaybackControlAppearance) -> String {
        if appearance == .pause {
            return String(localized: "Playing", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        }
        if appearance == .loading {
            return String(localized: "Loading", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        }
        return String(localized: "Paused", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }

    // MARK: - iPad floating capsule (Apple Music–style)

    private func padFloatingBar(_ item: NowPlaying) -> some View {
        HStack(spacing: 0) {
            padTransportControls(item)
                .frame(minWidth: 200, alignment: .leading)

            padNowPlayingBlock(item)
                .padding(.leading, usesIPadLayout ? 6 : 0)
                .frame(maxWidth: .infinity)

            if usesIPadLayout {
                iPadSecondaryActions(item)
            } else {
                padSecondaryActions(isLiveStream: item.isLiveStream)
                    .frame(minWidth: 140, alignment: .trailing)
            }
        }
        .padding(.leading, usesIPadLayout ? 10 : 20)
        .padding(.trailing, usesIPadLayout ? 14 : 20)
        .frame(minHeight: 64)
        .frame(maxWidth: usesIPadLayout ? LumaWideLayout.iPadMiniPlayerMaxWidth : 920)
        .background { if drawsOwnBackground { padCapsuleBackground } }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var padCapsuleBackground: some View {
        if #available(iOS 26.0, *), !LumaPerformance.preferCheapChrome {
            Capsule()
                .fill(Color.clear)
                .glassEffect(.regular, in: .capsule)
        } else {
            Capsule()
                .fill(Material.ultraThin)
        }
    }

    private var padButtonSide: CGFloat { usesIPadLayout ? 44 : 28 }

    private func padGlyph(
        _ symbolName: String,
        size: CGFloat,
        weight: Font.Weight,
        ink: Color,
        side: CGFloat
    ) -> some View {
        Image(systemName: symbolName)
            .font(.system(size: size, weight: weight))
            .foregroundStyle(ink)
            .frame(width: side, height: side)
            .contentShape(Rectangle())
    }

    private func padTransportControls(_ item: NowPlaying) -> some View {
        let state = item.state
        let modeLocked = !hasTrack || item.isLiveStream || !item.isAvailable
        let skipLocked = !item.isAvailable || item.isLiveStream
        let skipInk = primaryInk.opacity(item.isAvailable ? 1 : 0.35)

        return HStack(spacing: usesIPadLayout ? 0 : 18) {
            Button {
                HapticFeedback.light.trigger()
                Task { await container?.playerService.toggleShuffle() }
            } label: {
                padGlyph("shuffle", size: 15, weight: .semibold,
                         ink: state.isShuffled ? Color.lumaAccent : secondaryInk, side: padButtonSide)
            }
            .buttonStyle(.borderless)
            .disabled(modeLocked)
            .accessibilityLabel(String(localized: "Shuffle", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            .accessibilityValue(state.isShuffled ? String(localized: "On", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale) : String(localized: "Off", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))

            Button {
                skip(forward: false)
            } label: {
                padGlyph("backward.fill", size: 16, weight: .semibold, ink: skipInk, side: padButtonSide)
            }
            .buttonStyle(.borderless)
            .disabled(skipLocked)
            .accessibilityLabel(String(localized: "Skip to previous", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))

            Button {
                togglePlayback(item.appearance)
            } label: {
                padGlyph(item.appearance.systemImage, size: 22, weight: .bold,
                         ink: primaryInk.opacity(hasTrack ? 1 : 0.35), side: usesIPadLayout ? 44 : 36)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.borderless)
            .disabled(!hasTrack)
            .accessibilityLabel(playPauseLabel(item.appearance))

            Button {
                skip(forward: true)
            } label: {
                padGlyph("forward.fill", size: 16, weight: .semibold, ink: skipInk, side: padButtonSide)
            }
            .buttonStyle(.borderless)
            .disabled(skipLocked)
            .accessibilityLabel(String(localized: "Skip to next", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))

            Button {
                HapticFeedback.light.trigger()
                Task { await container?.playerService.setRepeatMode(state.repeatMode.next) }
            } label: {
                padGlyph(state.repeatMode.systemImage, size: 15, weight: .semibold,
                         ink: state.repeatMode != .off ? Color.lumaAccent : secondaryInk, side: padButtonSide)
            }
            .buttonStyle(.borderless)
            .disabled(modeLocked)
            .accessibilityLabel(String(localized: "Repeat", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        }
    }

    private func iPadSecondaryActions(_ item: NowPlaying) -> some View {
        let panelEnabled = hasTrack && !item.isLiveStream
        return HStack(spacing: 4) {
            TrackInfoSection(playerState: item.state, container: container,
                             contentColor: primaryInk, secondaryContentColor: secondaryInk,
                             glassTint: .clear, layout: .miniPlayer)

            PlayerPanelButton(panel: .lyrics, isEnabled: panelEnabled) {
                openLyricsPanel()
            } glyph: { symbol in
                iPadPanelGlyph(symbol)
            }

            PlayerPanelButton(panel: .queue, isEnabled: !item.isLiveStream) {
                openQueuePanel()
            } glyph: { symbol in
                iPadPanelGlyph(symbol)
            }
        }
    }

    private func iPadPanelGlyph(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: ImmersivePlayerMetrics.footerGlyph))
            .foregroundStyle(primaryInk)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }

    /// Red dot followed by the caller's "LIVE" caption.
    private func liveIndicator<Caption: View>(spacing: CGFloat, @ViewBuilder caption: () -> Caption) -> some View {
        let captionView = caption()
        return HStack(spacing: spacing) {
            Circle()
                .fill(Color.red)
                .frame(width: 6, height: 6)
            captionView
        }
    }

    private func padNowPlayingBlock(_ item: NowPlaying) -> some View {
        HStack(spacing: 12) {
            artwork(item.coverArtId, side: 44, isActive: item.isAvailable || !hasTrack)

            VStack(alignment: .leading, spacing: 2) {
                MarqueeText(text: item.title, font: .subheadline.weight(.semibold), color: primaryInk,
                            timing: .miniPlayer)
                if item.isLiveStream, hasTrack {
                    liveIndicator(spacing: 4) {
                        Text("LIVE")
                            .font(Font.caption2.weight(.bold))
                            .foregroundStyle(.red)
                    }
                } else if let artist = item.artist, hasTrack {
                    Text(artist)
                        .font(.caption)
                        .foregroundStyle(secondaryInk)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(queueSwipe(for: item.state, enabled: canSwipeToSkip(item), compact: false))
        }
        .contentShape(Rectangle())
        .onTapGesture {
            openFullPlayer()
        }
    }

    private func padMenuGlyph(_ symbolName: String, weight: Font.Weight, opacity: Double) -> some View {
        Image(systemName: symbolName)
            .font(.system(size: 17, weight: weight))
            .foregroundStyle(primaryInk.opacity(opacity))
            .frame(width: Self.padIconSide, height: Self.padIconSide)
            .contentShape(Rectangle())
    }

    private func padSecondaryActions(isLiveStream: Bool) -> some View {
        HStack(alignment: .center, spacing: 16) {
            Menu {
                Button {
                    openFullPlayer()
                } label: {
                    Label(String(localized: "Open Player", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), systemImage: "play.square.fill")
                }
                if let song = container?.playerState.currentTrack {
                    Divider()
                    Button {
                        toggleFavorite(songID: song.id)
                    } label: {
                        let starred = container?.isFavorite(itemType: .song, itemId: song.id) == true
                        Label(
                            starred ? String(localized: "Remove from Favorites", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale) : String(localized: "Add to Favorites", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                            systemImage: starred ? "star.slash" : "star"
                        )
                    }
                    .disabled(!isServerOnline)
                }
            } label: {
                padMenuGlyph("ellipsis", weight: .semibold, opacity: hasTrack ? 0.9 : 0.35)
            }
            .disabled(!hasTrack)
            .accessibilityLabel(String(localized: "More options", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))

            Button {
                guard hasTrack else { return }
                openLyricsPanel()
            } label: {
                padMenuGlyph("quote.bubble", weight: .medium, opacity: hasTrack && !isLiveStream ? 0.9 : 0.35)
            }
            .buttonStyle(.borderless)
            .disabled(!hasTrack || isLiveStream)
            .accessibilityLabel(String(localized: "Lyrics", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))

            Button {
                openQueuePanel()
            } label: {
                padMenuGlyph("list.bullet", weight: .medium, opacity: isLiveStream ? 0.35 : 0.9)
            }
            .buttonStyle(.borderless)
            .disabled(isLiveStream)
            .accessibilityLabel(String(localized: "Queue", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        }
    }

    // MARK: - iPhone bars

    /// Compact pill content for the minimized tab bar: art · title/artist · play.
    private func inlineBar(_ item: NowPlaying) -> some View {
        HStack(alignment: .center, spacing: 10) {
            artwork(item.coverArtId, side: 28, isActive: item.isAvailable || !hasTrack)

            miniPlayerTitle(item, subtitle: item.artist, compact: true)

            playPauseButton(item.appearance, compact: true)
        }
        .padding(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
        .background { miniPlayerSurface }
    }

    /// Title block shared by both iPhone bar sizes. The marquee and the swipe
    /// transition keep their own state.
    private func miniPlayerTitle(_ item: NowPlaying, subtitle: String?, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 1 : 2) {
            MarqueeText(
                text: item.title,
                font: compact ? .subheadline.weight(.semibold) : .lumaCellTitle,
                color: primaryInk,
                timing: .miniPlayer
            )

            if let subtitle, hasTrack {
                Text(verbatim: subtitle)
                    .font(compact ? .caption2 : .lumaCaption)
                    .foregroundStyle(secondaryInk)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(queueSwipe(for: item.state, enabled: canSwipeToSkip(item), compact: compact))
    }

    /// Artist line, or the offline hint when the track cannot play right now.
    private func expandedSubtitle(_ item: NowPlaying) -> String? {
        guard hasTrack else { return nil }
        guard item.isAvailable else {
            return String(localized: "Reconnect to resume", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        }
        return item.artist
    }

    private func expandedBar(_ item: NowPlaying) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: LumaSpacing.m) {
                artwork(item.coverArtId, side: 36, isActive: item.isAvailable || !hasTrack)

                miniPlayerTitle(item, subtitle: expandedSubtitle(item), compact: false)

                HStack(spacing: LumaSpacing.s) {
                    playPauseButton(item.appearance, compact: false)
                    if item.isAvailable, !item.isLiveStream {
                        nextTrackButton
                    }
                }
                .frame(minHeight: Self.hitTarget)
            }
            .padding(.horizontal, LumaSpacing.l)
            .padding(.vertical, LumaSpacing.m)

            expandedFooter(item)
        }
        .background { miniPlayerSurface }
    }

    /// The iPhone mini player before iOS 26, which has no tab bottom accessory. It
    /// follows Music on iOS 18: a rounded bar floating just above the tab bar with the
    /// artwork, the title, play/pause and next.
    private func legacyFloatingBar(_ item: NowPlaying) -> some View {
        HStack(spacing: LumaSpacing.m) {
            artwork(item.coverArtId, side: 40, isActive: item.isAvailable || !hasTrack)

            // Title only, as in Music. The offline hint still shows when playback can't resume.
            miniPlayerTitle(item, subtitle: hasTrack && !item.isAvailable ? expandedSubtitle(item) : nil,
                            compact: false)

            HStack(spacing: 0) {
                playPauseButton(item.appearance, compact: false)
                if item.isAvailable, !item.isLiveStream {
                    nextTrackButton
                }
            }
        }
        .padding(EdgeInsets(top: LumaSpacing.s, leading: LumaSpacing.s,
                            bottom: LumaSpacing.s, trailing: LumaSpacing.xs))
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
        .padding(EdgeInsets(top: LumaSpacing.xs, leading: LumaSpacing.s,
                            bottom: LumaSpacing.s, trailing: LumaSpacing.s))
    }

    private var nextTrackButton: some View {
        Button {
            skip(forward: true)
        } label: {
            Image(systemName: "forward.fill")
                .font(.title3)
                .foregroundStyle(primaryInk)
                .frame(minWidth: Self.hitTarget, minHeight: Self.hitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(String(localized: "Skip to next", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
    }

    /// Bottom strip of the expanded bar: a LIVE tag for radio, the progress line for songs.
    @ViewBuilder
    private func expandedFooter(_ item: NowPlaying) -> some View {
        if hasTrack, item.isLiveStream {
            liveIndicator(spacing: LumaSpacing.xs) {
                Text("LIVE")
                    .font(Font.caption2)
                    .fontWeight(Font.Weight.bold)
                    .foregroundStyle(.red)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, LumaSpacing.l)
            .frame(height: MiniPlayerMetrics.progressThickness)
            .accessibilityHidden(true)
        } else if hasTrack {
            // Isolate position observation so artwork/title/buttons don't rebuild at 2 Hz.
            MiniPlayerProgressCapsule(
                state: item.state,
                isAvailable: item.isAvailable,
                isHidden: showingFullPlayer
            )
        }
    }

    @ViewBuilder
    private func artwork(_ coverID: String, side: CGFloat, isActive: Bool) -> some View {
        if coverID.isEmpty {
            MusicPlaceholderArtwork()
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: side * 0.22, style: .continuous))
        } else {
            CoverArtCard(id: coverID, size: side, cornerRadius: side * 0.22, isPlaybackCover: true)
                .opacity(isActive ? 1.0 : 0.5)
        }
    }

    private func playPauseButton(_ appearance: PlaybackControlAppearance, compact: Bool) -> some View {
        Button {
            togglePlayback(appearance)
        } label: {
            Image(systemName: appearance.systemImage)
                .font(compact ? .body.weight(.semibold) : .title3)
                .foregroundStyle(primaryInk)
                .opacity(hasTrack ? 1.0 : 0.35)
                .frame(minWidth: Self.hitTarget, minHeight: Self.hitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(!hasTrack)
        .accessibilityLabel(playPauseLabel(appearance))
        .accessibilityValue(spokenPlaybackState(appearance))
    }
}

private enum MiniPlayerMetrics {
    /// Height of the progress line and of the LIVE strip that replaces it.
    static let progressThickness: CGFloat = 3
}

/// Applies whole-bar tap-to-open only for compact / accessory layouts.
private struct MiniPlayerTapOpenModifier: ViewModifier {
    let isEnabled: Bool
    let open: () -> Void

    func body(content: Content) -> some View {
        if isEnabled {
            content
                .contentShape(.rect)
                .onTapGesture(perform: open)
        } else {
            content
        }
    }
}

/// Progress capsule leaf — sole mini-player reader of `playerState.position` (2 Hz).
private struct MiniPlayerProgressCapsule: View {
    let state: PlayerState
    let isAvailable: Bool
    let isHidden: Bool

    /// Share of the song already played; zero while hidden or before a duration is known.
    private var playedFraction: Double {
        if isHidden || state.duration <= 0 { return 0 }
        return state.position / state.duration
    }

    private var barInk: Color {
        isAvailable ? Color.lumaAccent : Color.secondary.opacity(0.3)
    }

    var body: some View {
        let fraction = playedFraction
        GeometryReader { proxy in
            Capsule()
                .fill(barInk)
                .frame(width: proxy.size.width * CGFloat(fraction), height: MiniPlayerMetrics.progressThickness)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: MiniPlayerMetrics.progressThickness)
        .accessibilityHidden(true)
    }
}

// Turns the iOS 26 accessory placement into a plain Bool, so the main view never has to
// mention `TabViewBottomAccessoryPlacement`, which older systems do not have.
@available(macOS 26.0, iOS 26.0, *)
private struct AccessoryPlacementReader<Content: View>: View {
    @Environment(\.tabViewBottomAccessoryPlacement) private var accessoryPlacement: TabViewBottomAccessoryPlacement?
    @ViewBuilder let makeContent: (Bool) -> Content

    var body: some View {
        makeContent(accessoryPlacement == .inline)
    }
}
