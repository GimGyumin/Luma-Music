// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Combine
import AppIntents
import SwiftUI
import SwiftData
import SwiftSonic
import OSLog

import AVKit
import AVFoundation

nonisolated enum PlayerSurface { case player, lyrics, queue }

/// 9:11 ≈ 4.5:5.5 split for wide Now Playing when a side panel is open.
extension View {
    /// Wide layouts keep the transport footer in the bottom safe-area inset; other
    /// layouts return the view untouched.
    @ViewBuilder
    fileprivate func lumaDesktopPlayerFooter<Footer: View>(
        isEnabled: Bool,
        @ViewBuilder footer: () -> Footer
    ) -> some View {
        if isEnabled {
            safeAreaInset(edge: .bottom, spacing: 0, content: footer)
        } else {
            self
        }
    }
}

/// Inputs that decide the player palette; the colour task reruns whenever one changes.
private struct PlayerPaletteKey: Equatable {
    let artworkID: String?
    let overrideColor: Color?
    let isActive: Bool
    let serverID: UUID?
    let uploadVersion: Int
    let artworkRevision: UInt64
    let allowsArtworkNetwork: Bool
}

struct FullPlayerView: View {
    @Environment(\.appContainer) var container
    @Environment(DominantColorExtractor.self) private var colorExtractor
    @Environment(\.dynamicTypeSize) var typeSize
    @Environment(\.colorSchemeContrast) var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.horizontalSizeClass) var horizontalSizeClass
    @Environment(\.verticalSizeClass) var verticalSizeClass
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) var appPhase
    @AppStorage("luma.visuals.animatedArtwork") private var animatedArtwork = true
    @AppStorage(ImmersiveArtworkSettings.forceKey) var forceImmersiveAlbums = false

    var onClose: (() -> Void)? = nil
    var openWithLyrics: Bool = false
    var openWithQueue: Bool = false
    /// Siri can request the translation or pronunciation layer; normal internal
    /// navigation leaves this at `.lyrics`.
    var openWithLyricsMode: LumaLyricsViewMode = .lyrics

    @State private var fallbackViewModel = FullPlayerViewModel()
    @State var blendUnavailable: QueueBlendUnavailable?
    var vm: FullPlayerViewModel { container?.fullPlayerViewModel ?? fallbackViewModel }
    /// Text and glyph colours chosen by the view model for the current artwork.
    var primaryInk: Color { vm.contentColor }
    var secondaryInk: Color { vm.secondaryContentColor }
    var playbackService: (any PlayerServiceProtocol)? { container?.playerService }
    /// Queue and side panels follow the artwork's light or dark backdrop.
    var queueColorScheme: ColorScheme { vm.isLightBackground ? .light : .dark }
    @AppStorage("coverArtUploadVersion") private var artworkUploadVersion = 0
    /// Local high-quality artwork resolved across the track/album/download candidates.
    @State var resolvedArtworkID: String?
    @State var resolvedArtworkImage: PlatformImage?
    @State var dedicatedArtworkResult: (key: ApplePlaybackArtworkLoader.Key, artwork: LoadedAppleArtwork?,
                                                catalog: MotionArtworkCatalogID?)?
    @State var resolvedArtworkTrackID: String?
    /// Lower-centre colour reported by the same backdrop that paints the player.
    /// Device automation can open the player directly on a surface. Normal launches
    /// never set this variable; `NativeSearchLifecycle` uses the same pattern for URLs.
    @State var surface: PlayerSurface
    private static var initialSurface: PlayerSurface {
        ProcessInfo.processInfo.environment["LUMA_TEST_PLAYER_SURFACE"] == "lyrics" ? .lyrics : .player
    }
    var showLyrics: Bool { surface == .lyrics }
    @State var loadedLyricsViewModel: LyricsViewModel?
    struct LyricsTrackKey: Equatable {
        let songID: String
        let serverID: UUID
    }

    var lyricsTrackKey: LyricsTrackKey? {
        guard let songID = container?.playerState.currentTrack?.id,
              let serverID = container?.serverState.activeServer?.id else { return nil }
        return LyricsTrackKey(songID: songID, serverID: serverID)
    }

    /// Changes when the queue's *next* track changes, so the flow background can
    /// have its blurred artwork texture ready before the listener skips.
    private struct ArtworkPrefetchKey: Equatable {
        let current: String?
        let next: String?
        let queueRevision: UInt64
        let playerVisible: Bool
    }

    private var artworkPrefetchKey: ArtworkPrefetchKey? {
        guard let state = container?.playerState, !state.isLiveStream else { return nil }
        let nextID = state.queue.indices.contains(state.currentIndex + 1)
            ? state.queue[state.currentIndex + 1].id : nil
        guard let nextID else { return nil }
        return ArtworkPrefetchKey(current: state.currentTrack?.id, next: nextID,
                                  queueRevision: state.queueRevision,
                                  playerVisible: surface == .player)
    }

    @State var appliedLyricsMode = false
    @State var pendingLyricsMode: LumaLyricsViewMode?
    @State var lyricsVisibilityOwner = UUID()
    @State var atmosphereReady = false
    @State var isRotating = false
    @State private var openTrace: PerformanceTrace?
    @State var isLandscapeViewport = false
    @State private var atmosphereTask: Task<Void, Never>?
    @Namespace var queueMorphSpace

    init(onClose: (() -> Void)? = nil, openWithLyrics: Bool = false, openWithQueue: Bool = false,
         openWithLyricsMode: LumaLyricsViewMode = .lyrics) {
        self.onClose = onClose
        self.openWithLyrics = openWithLyrics
        self.openWithQueue = openWithQueue
        self.openWithLyricsMode = openWithLyricsMode
        _surface = State(initialValue: openWithQueue ? .queue : (openWithLyrics ? .lyrics : Self.initialSurface))
    }

    /// Playing artwork nearly fills the phone width, matching the system Music player.
    static let playerCoverHPaddingCompact: CGFloat = LumaSpacing.xxl
    static let playerCoverHPaddingRegular: CGFloat = 96
    /// Paused artwork keeps its layout slot and contracts around its center. Keeping the
    /// slot stable prevents the title, scrubber, and transport controls from jumping.
    static let playerCoverPausedScale = PlayerArtworkPlaybackModifier.pausedScale
    private static let coverToTitleGap: CGFloat = LumaSpacing.xl
    private static let controlsRowSpacing: CGFloat = LumaSpacing.l
    /// Align the compact player's lower chrome with the vertical rhythm of Music.app.
    private static let playerChromeYOffset: CGFloat = 12
    @State var playerTopInset: CGFloat = 36
    @State private var playerViewportHeight: CGFloat = 844

    var hasPlaybackItem: Bool {
        guard let state = container?.playerState else { return false }
        return state.currentTrack != nil || state.isLiveStream
    }

    var body: some View {
        if let state = container?.playerState {
            let themeCoverId = resolvedPlayerCoverId(state)
            let themeKey = PlayerPaletteKey(
                artworkID: themeCoverId,
                overrideColor: colorExtractor.colorOverride(for: themeCoverId ?? ""),
                isActive: AppForeground.shared.isVisible,
                serverID: container?.serverState.activeServer?.id,
                uploadVersion: artworkUploadVersion,
                artworkRevision: vm.artworkRevision,
                allowsArtworkNetwork: container?.artworkImageCache.allowsNetworkDownloads == true
            )
            content(state)
                .onGeometryChange(for: Bool.self) { geometry in
                    geometry.size.width > geometry.size.height
                } action: { isLandscapeViewport = $0 }
                .background {
                    PlayerRotationObserver { rotating in
                        var transaction = Transaction()
                        transaction.disablesAnimations = true
                        withTransaction(transaction) { isRotating = rotating }
                    }
                    .frame(width: .zero, height: .zero)
                    .allowsHitTesting(false)
                }
                // Rotation geometry snaps to the new viewport, while leaf animations
                // (notably play/pause artwork scaling) retain their own transactions.
                .animation(nil, value: isRotating)
                .appEntityIdentifier(nowPlayingEntityIdentifier(state))
                .onReceive(NotificationCenter.default.publisher(for: .lumaOpenFullPlayerLyrics)) { note in
                    guard state.currentTrack != nil else { return }
                    selectSurface(.lyrics)
                    guard let raw = note.userInfo?["mode"] as? String,
                          let mode = LumaLyricsViewMode(rawValue: raw) else { return }
                    if let lyricsViewModel {
                        Task { await applyLyricsMode(mode, to: lyricsViewModel) }
                    } else {
                        pendingLyricsMode = mode
                    }
                }
                .task(id: themeKey) {
                    guard AppForeground.shared.isVisible else { return }
                    for attempt in 0..<3 {
                        if attempt > 0 {
                            do { try await Task.sleep(for: .seconds(attempt * 2)) } catch { return }
                        }
                        guard !Task.isCancelled else { return }
                        await vm.updateColors(
                            for: themeCoverId, colorExtractor: colorExtractor,
                            container: container, uploadVersion: artworkUploadVersion
                        )
                        guard let themeCoverId, vm.coverImage(for: themeCoverId) == nil else { return }
                    }
                }
                .task(id: artworkPrefetchKey) {
                    // Warm one 96 px flow texture for the queue's next sleeve. The
                    // texture cache is identity-keyed, so prefetching the same
                    // thumbnail the next track resolves makes its album-change
                    // crossfade immediate. Local artwork only: this must never
                    // compete with audio or the visible cover for a transfer.
                    guard animatedArtwork, !reduceMotion, appPhase == .active,
                          surface == .player, !LumaPerformance.budget.isLowPowerMode,
                          let nextArtworkID = nextQueueArtworkID,
                          nextArtworkID != resolvedPlayerCoverId(state) else { return }
                    let image = await container?.artworkImageCache.load(
                        coverArtId: nextArtworkID, tier: .thumb, allowNetwork: false
                    )
                    guard !Task.isCancelled, let image else { return }
                    _ = await LumaFlowResources.shared.texture(for: image)
                }
                .task(id: lyricsTrackKey) { await prepareLyricsModel(for: state) }
                .task(id: "\(state.currentTrack?.id ?? "none")-\(artworkUploadVersion)-\(vm.artworkRevision)") {
                    let track = state.currentTrack
                    let trackID = track?.id
                    if resolvedArtworkTrackID != trackID {
                        resolvedArtworkTrackID = nil
                        resolvedArtworkID = nil
                        resolvedArtworkImage = nil
                    }
                    guard let track,
                          let local = await container?.localPlaybackArtwork(for: track),
                          !Task.isCancelled,
                          state.currentTrack?.id == track.id else { return }
                    resolvedArtworkTrackID = track.id
                    resolvedArtworkID = local.id
                    resolvedArtworkImage = local.image
                }
                .task(id: dedicatedArtworkKey) { [key = dedicatedArtworkKey] in
                    guard let key, let loader = container?.applePlaybackArtwork else {
                        dedicatedArtworkResult = nil
                        return
                    }
                    guard dedicatedArtworkResult?.key != key else { return }
                    let artwork = await loader.load(key)
                    guard !Task.isCancelled, dedicatedArtworkKey == key else { return }
                    dedicatedArtworkResult = (key, artwork.image, artwork.catalog)
                }
                .onChange(of: appPhase) { _, phase in
                    lyricsViewModel?.setScenePhase(phase)
                    if phase == .active { showLyricsChrome() }
                }
                .onChange(of: state.playbackState) { _, newPlaybackState in
                    lyricsViewModel?.reconcileTracking()
                    MusicHapticsController.shared.setPlaying(newPlaybackState == .playing)
                }
                .onChange(of: surface) { _, newSurface in
                    Logger.ui.info("[PLAYER-SURFACE] run=\(RuntimeDiagnostics.sessionID, privacy: .public) surface=\(String(describing: newSurface), privacy: .public) animated_artwork=\(animatedArtwork, privacy: .public) budget=\(LumaPerformance.budget.summary, privacy: .public)")
                    if newSurface == .lyrics {
                        if lyricsViewModel?.shouldAutoDismissLyrics == true {
                            surface = .player
                            return
                        }
                        lyricsViewModel?.setVisible(true, owner: lyricsVisibilityOwner)
                        showLyricsChrome()
                    } else {
                        lyricsViewModel?.prefersHiddenChrome = false
                        lyricsViewModel?.setVisible(false, owner: lyricsVisibilityOwner)
                    }
                }
                .onChange(of: lyricsViewModel?.shouldAutoDismissLyrics) { _, shouldDismiss in
                    if shouldDismiss == true, showLyrics {
                        selectSurface(.player)
                    }
                }
                .onAppear {
                    LumaFlowResources.shared.prewarm()
                    MemoryFootprintProbe.report("player_open")
                    Logger.ui.info("[PLAYER-VIEW] run=\(RuntimeDiagnostics.sessionID, privacy: .public) event=appear animated_artwork=\(animatedArtwork, privacy: .public) budget=\(LumaPerformance.budget.summary, privacy: .public)")
                    if openTrace == nil {
                        let trace = DiagnosticsCenter.shared.begin(.playerOpen)
                        openTrace = trace
                        finishOnNextTurn(trace)
                    }
                    if surface == .queue, state.isLiveStream { surface = .player }
                    MusicHapticsController.shared.setPlaying(state.playbackState == .playing)
                    lyricsViewModel?.setVisible(showLyrics, owner: lyricsVisibilityOwner)
                    atmosphereReady = false
                    atmosphereTask?.cancel()
                    atmosphereTask = Task { @MainActor in
                        // Keep the artwork still through the mini-player zoom.
                        do { try await Task.sleep(for: .milliseconds(420)) } catch { return }
                        atmosphereReady = true
                    }
                    if showLyrics { showLyricsChrome() }
                }
                .onDisappear {
                    captureLyricsPresentation()
                    MemoryFootprintProbe.report("player_close")
                    Logger.ui.info("[PLAYER-VIEW] run=\(RuntimeDiagnostics.sessionID, privacy: .public) event=disappear")
                    openTrace?.finish(.cancelled)
                    openTrace = nil
                    finishOnNextTurn(DiagnosticsCenter.shared.begin(.playerClose))
                    atmosphereTask?.cancel()
                    atmosphereTask = nil
                    atmosphereReady = false
                    loadedLyricsViewModel?.setVisible(false, owner: lyricsVisibilityOwner)
                    MusicHapticsController.shared.setPlaying(false)
                }
                .task {
                    guard MemoryFootprintProbe.isEnabled else { return }
                    try? await Task.sleep(for: .seconds(5))
                    MemoryFootprintProbe.report("player_5s")
                }
        }
    }

    /// Ends a diagnostics trace on the next main-actor turn, after the frame that started it.
    private func finishOnNextTurn(_ trace: PerformanceTrace) {
        Task { @MainActor in
            await Task.yield()
            trace.finish(Task.isCancelled ? .cancelled : .success)
        }
    }

    @MainActor
    private func nowPlayingEntityIdentifier(_ state: PlayerState) -> EntityIdentifier? {
        guard #available(iOS 27.0, macOS 27.0, *),
              let song = state.currentTrack else { return nil }
        return OnscreenEntityAnnotation.songIdentifier(
            for: song,
            serverId: container?.serverState.activeServer?.id
        )
    }

    func closePlayerPanel() {
        selectSurface(.player)
    }

    func selectSurface(_ destination: PlayerSurface) {
        // Portrait animates individual layers rather than the whole layout.
        withAnimation(usesReferencePortraitLayout || reduceMotion ? nil : LumaAnimation.surface) {
            surface = destination
        }
    }

    @ViewBuilder
    func content(_ state: PlayerState) -> some View {
        let coverArtId = resolvedPlayerCoverId(state) ?? ""
        let isIPad = usesIPadPlayerLayout
        let waitsForCover = !isIPad && surface == .player && isWaitingForDedicatedArtwork
        let atmosphereColor: Color = {
            if waitsForCover { return .black }
            if !isIPad, surface == .player, let color = dedicatedArtwork?.resource.frame.background {
                return Color(appleColor: color)
            }
            if let prepared = vm.themeColor(for: coverArtId, serverID: container?.serverState.activeServer?.id) { return prepared }
            let source = colorExtractor.colorOverride(for: coverArtId)
                ?? colorExtractor.cachedColor(for: coverArtId) ?? .black
            if source == .black || source == .clear { return .black }
            return CoverColorRefiner.playerAtmosphere(from: source).pageColor
        }()
        let isPlaying = state.playbackState.hasPlaybackIntent
        let showingQueue = isQueueVisible(state)
        let backdropAnimation = reduceMotion ? PortraitPlayerSurfaceMotion.reduced : PortraitPlayerSurfaceMotion.queue

        let foreground = surfaceStack(state, coverArtId: coverArtId, isPlaying: isPlaying,
                                      showingQueue: showingQueue, backgroundColor: atmosphereColor)
            .overlay {
                if !usesWidePlayerLayout && !usesPhoneLandscape && typeSize.isAccessibilitySize {
                    portraitFooter(state)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .lumaContentWidth(.fill)
            .lumaDesktopPlayerFooter(isEnabled: usesWidePlayerLayout && !usesLandscapeColumns) {
                sharedFooter(state)
            }
            .environment(\.marqueePaused, showLyrics || showingQueue || isRotating || appPhase != .active)
            .environment(\.lumaPlayingAccent, LumaColors.accentForeground(on: atmosphereColor))

        if !hasPlaybackItem {
            foreground.background {
                // Neutral, a step darker than the empty artwork square.
                Color(.sRGB, red: 28 / 255, green: 28 / 255, blue: 30 / 255)
                    .ignoresSafeArea()
            }
        } else if isIPad {
            // The backdrop is a sibling of the controls. Only artwork inputs can
            // replace its palette, even when an immersive sleeve becomes available.
            ZStack {
                AppleMusicArtworkBackdropView(
                    coverArtID: coverArtId,
                    image: playerCoverImage(for: coverArtId),
                    palette: container?.artworkImageCache.preparedPalette(for: coverArtId),
                    fallbackColor: atmosphereColor,
                    role: .iPad
                )
                foreground
            }
        } else {
            // The flat page is the fallback and the contrast floor. On lyrics, the
            // flow is the whole surface; on the standard Now Playing page it adds
            // the blurred, slowly moving artwork field Music uses behind the
            // sleeve, while an immersive (tall) sleeve stays full-bleed and opaque.
            let hiddenBehindImmersiveSleeve = usesImmersivePortraitLayout && surface == .player
            let showsFlow = LumaFlowVisibility.showsFlow(surface: surface, immersiveSleeve: immersiveArtworkEnabled)
            foreground.background {
                ZStack {
                    LinearGradient(colors: [vm.playerPageTop, vm.playerPageMid, vm.playerPageBottom],
                                   startPoint: .top, endPoint: .bottom)
                    LumaFlowBackground(
                        coverImage: playerCoverImage(for: coverArtId),
                        fallbackColor: pageIndependentBackdropColor(coverArtId: coverArtId, waitsForCover: waitsForCover),
                        isPlaying: state.playbackState == .playing,
                        animated: animatedArtwork && atmosphereReady && !isRotating,
                        // `isPresented` gates the Metal renderer. Leaving it true
                        // while the view was faded to 0 kept a hidden 30/60 fps GPU
                        // pass alive behind immersive pages.
                        isPresented: LumaFlowVisibility.isPresented(
                            surface: surface, waitsForCover: waitsForCover,
                            immersiveSleeve: immersiveArtworkEnabled
                        )
                    )
                    .animation(waitsForCover ? nil : backdropAnimation) {
                        $0.opacity(waitsForCover || hiddenBehindImmersiveSleeve || !showsFlow ? 0 : 1)
                    }
                }
                .ignoresSafeArea()
            }
        }
    }

    /// The flow background's placeholder colour. Unlike `atmosphereColor`, it does not
    /// depend on the visible page, so Now Playing and queue start from the same colour.
    private func pageIndependentBackdropColor(coverArtId: String, waitsForCover: Bool) -> Color {
        if waitsForCover { return .black }
        if let prepared = vm.themeColor(for: coverArtId, serverID: container?.serverState.activeServer?.id) { return prepared }
        let source = colorExtractor.colorOverride(for: coverArtId) ?? colorExtractor.cachedColor(for: coverArtId) ?? .black
        if source == .black || source == .clear { return .black }
        return CoverColorRefiner.playerAtmosphere(from: source).pageColor
    }

    @ViewBuilder
    private func surfaceStack(_ state: PlayerState, coverArtId: String, isPlaying: Bool,
                              showingQueue: Bool, backgroundColor: Color) -> some View {
        if usesLandscapeColumns {
            phoneLandscapeSurface(state, coverArtId: coverArtId, showingQueue: showingQueue,
                                  backgroundColor: backgroundColor)
        } else if usesWidePlayerLayout {
            desktopSurfaceStack(state, coverArtId: coverArtId, isPlaying: isPlaying, showingQueue: showingQueue)
        } else if usesReferencePortraitLayout {
            portraitPlayer(state, coverArtId: coverArtId, backgroundColor: backgroundColor)
        } else {
        let hideChrome = showLyrics && (lyricsViewModel?.prefersHiddenChrome == true)
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                flowGap((showLyrics || showingQueue) ? surfaceHeaderTopInset : playerTopInset)

                ZStack {
                    if let activeLyrics = lyricsViewModel {
                        flowingLyricsContent(
                            state,
                            activeLyrics: activeLyrics,
                            hideChrome: hideChrome
                        )
                        .opacity(showLyrics ? 1 : 0)
                        .allowsHitTesting(showLyrics)
                        .accessibilityHidden(!showLyrics)
                        .animation(.easeInOut(duration: 0.20), value: showLyrics)
                    }
                    if showingQueue {
                        flowingQueueContent(state)
                    }

                    flowingCover(
                        state,
                        coverArtId: coverArtId,
                        isSource: surface == .player,
                        isPlaying: isPlaying
                    )
                    .allowsHitTesting(surface == .player)
                }
                .frame(
                    maxWidth: .infinity,
                    maxHeight: showLyrics
                        ? (hideChrome
                            ? max(300, playerViewportHeight)
                            : max(300, min(440, playerViewportHeight * 0.50)))
                        : .infinity
                )
                .animation(reduceMotion ? nil : LumaAnimation.chrome, value: hideChrome)

                flowGap(Self.coverToTitleGap)
                    .frame(maxHeight: hideChrome ? 0 : Self.coverToTitleGap)
                    .opacity(hideChrome ? 0 : 1)

                VStack(spacing: 0) {
                    if surface == .player {
                        TrackInfoSection(
                            playerState: state,
                            container: container,
                            contentColor: primaryInk,
                            secondaryContentColor: secondaryInk,
                            glassTint: vm.glassTint,
                            layout: .standard,
                            showLyrics: false,
                            showsTranslateBelowMenu: false,
                            showsFavoriteStar: true,
                            lyricsViewModel: lyricsViewModel
                        )
                        .transition(.identity)
                        .padding(.horizontal, LumaSpacing.l)
                    }

                    if (surface == .player || surface == .lyrics || surface == .queue), !state.isLiveStream {
                        ScrubberView(
                            playerState: state,
                            playerService: playbackService,
                            contentColor: primaryInk,
                            secondaryContentColor: secondaryInk,
                            sliderPalette: playerControlPalette
                        )
                        .padding(.horizontal, LumaSpacing.l)
                        .padding(.top, showingQueue ? 0 : LumaSpacing.xxxl + LumaSpacing.xs)
                        .disabled(!state.isPlaybackAvailable || !state.isSeekable)
                        .opacity(state.isPlaybackAvailable && state.isSeekable ? 1.0 : 0.4)
                    }

                    if surface == .player || surface == .lyrics || surface == .queue {
                        PlaybackControlsView(
                            playerState: state,
                            playerService: playbackService,
                            isPlaybackAvailable: state.isPlaybackAvailable,
                            contentColor: primaryInk,
                            secondaryContentColor: secondaryInk,
                            phonePortraitControls: true
                        )
                        .padding(.top, Self.controlsRowSpacing)

                        if typeSize < .accessibility1 {
                            VolumeSection(contentColor: primaryInk, secondaryContentColor: secondaryInk,
                                          sliderPalette: playerControlPalette)
                                .padding(.horizontal, LumaSpacing.xxl)
                                .padding(.top, Self.controlsRowSpacing + 6)
                        }
                    }
                }
                .modifier(lyricsChromeTransform(hideChrome))
                .frame(maxHeight: hideChrome ? 0 : nil)
                .clipped()
                .offset(y: Self.playerChromeYOffset)

                // All compact surfaces share one lower-chrome baseline so switching between
                // player, lyrics, and queue never makes the controls jump upward.
                flowGap(hideChrome ? 0 : (showingQueue ? LumaSpacing.xs : 4))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(LumaAnimation.surface, value: surface)

            // Reserve content space; the single toolbar lives above all three
            // surfaces and therefore never changes identity or layout on selection.
            Color.clear.frame(height: hideChrome ? 0 : ImmersivePlayerMetrics.flowingFooterReservation)
        }
        .overlay(alignment: .top) { dismissHandleBar.padding(.top, 2) }
        .background {
            GeometryReader { geo in
                Color.clear
                    .onAppear {
                        playerTopInset = max(geo.safeAreaInsets.top, 0) + 14
                        playerViewportHeight = geo.size.height
                    }
                    .onChange(of: geo.safeAreaInsets.top) { _, top in
                        playerTopInset = max(top, 0) + 14
                    }
                    .onChange(of: geo.size.height) { _, height in
                        playerViewportHeight = height
                    }
            }
        }
        } // end compact flowing
    }

    var playerControlPalette: ImmersiveSliderPalette {
        .make(background: vm.atmosphereBottom, tint: vm.atmosphereMid, usesDarkInk: vm.isLightBackground)
    }

    @ViewBuilder
    private func sharedFooter(_ state: PlayerState) -> some View {
        // Only the phone player folds its footer while reading lyrics. The wide
        // player keeps the transport footprint fixed so scrolling never resizes
        // the lyric viewport or the height-derived artwork column.
        let hideChrome = !usesDesktopDetail
            && showLyrics
            && lyricsViewModel?.prefersHiddenChrome == true
        VStack(spacing: 0) {
            if surface == .player, !usesWidePlayerLayout {
                if !state.isLiveStream {
                    ScrubberView(
                        playerState: state,
                        playerService: playbackService,
                        contentColor: primaryInk,
                        secondaryContentColor: secondaryInk,
                        sliderPalette: playerControlPalette
                    )
                    .padding(.horizontal, LumaSpacing.l)
                    .padding(.top, LumaSpacing.m)
                    .disabled(!state.isPlaybackAvailable || !state.isSeekable)
                    .opacity(state.isPlaybackAvailable && state.isSeekable ? 1.0 : 0.4)
                }

                PlaybackControlsView(
                    playerState: state,
                    playerService: playbackService,
                    isPlaybackAvailable: state.isPlaybackAvailable,
                    contentColor: primaryInk,
                    secondaryContentColor: secondaryInk
                )
                .padding(.top, LumaSpacing.s)

                if typeSize < .accessibility1 {
                    VolumeSection(contentColor: primaryInk, secondaryContentColor: secondaryInk,
                                          sliderPalette: playerControlPalette)
                        .padding(.horizontal, LumaSpacing.l)
                        .padding(.top, LumaSpacing.s)
                }
            }

            BottomToolbar(
                surface: $surface,
                isLiveStream: state.isLiveStream,
                lyricsEnabled: lyricsViewModel?.isLyricsButtonEnabled ?? false,
                lyricsViewModel: lyricsViewModel,
                // Wide player: translation moves to the lyric-column Sing slot.
                translateEnabled: usesWidePlayerLayout
                    ? false
                    : (lyricsViewModel.map(shouldShowLyricsTranslate) ?? false),
                contentColor: primaryInk,
                secondaryContentColor: secondaryInk,
                playerState: state,
                spreadToEdges: usesWidePlayerLayout,
                showsRouteName: usesIPadPlayerLayout || !usesWidePlayerLayout,
                routeNameAlongsideIcon: usesIPadPlayerLayout,
                controlPalette: playerControlPalette
            )
            .padding(.horizontal, usesIPadPlayerLayout ? LumaSpacing.xxl : (usesWidePlayerLayout ? LumaSpacing.xxxl : LumaSpacing.l))
            .padding(.top, usesWidePlayerLayout ? LumaSpacing.xs : LumaSpacing.m)
            .padding(.bottom, usesIPadPlayerLayout ? 18 : LumaSpacing.xxl)
            .safeAreaPadding(.horizontal, usesWidePlayerLayout ? LumaSpacing.xl : 0)
        }
        .modifier(lyricsChromeTransform(hideChrome))
        .frame(maxHeight: hideChrome ? 0 : nil)
        .clipped()
    }

    var dismissHandleBar: some View {
        PlayerDismissHandle(
            contentColor: (usesImmersivePortraitLayout || usesPhoneLandscape) ? ImmersivePlayerInk.primary : primaryInk,
            action: closePlayer
        )
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .top)
        .contentShape(Rectangle())
    }

    func closePlayer() {
        if let onClose {
            onClose()
        } else {
            dismiss()
        }
    }
}

struct PlayerLyricsChromeVisibility: ViewModifier {
    let hidden: Bool
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        content
            .opacity(hidden ? 0 : 1)
            .offset(y: hidden && !reduceMotion ? 14 : 0)
            .allowsHitTesting(!hidden)
            .accessibilityHidden(hidden)
    }
}
