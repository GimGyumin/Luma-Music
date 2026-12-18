// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Combine
import SwiftUI
import SwiftData
import OSLog
import Foundation
// BGTask is not annotated for Sendable; the system calls `setTaskCompleted` from any thread.
@preconcurrency import BackgroundTasks
import Synchronization
import UIKit

@main
struct LumaApp: App {
    @UIApplicationDelegateAdaptor(LumaAppDelegate.self) private var appDelegate

    @AppStorage(ReplayHistorySync.enabledKey) private var replayEnabled = true
    @State private var container: AppContainer?
    @State private var bootFailureMessage: String?
    @State private var bootAttempt = 0
    @State private var chromeAppearance = ChromeAppearance()
    @AppStorage(AppUILanguage.storageKey) private var appLanguageCode = ""
    @AppStorage(AppleArtworkNetworkAccess.lookupKey) private var appleArtworkLookup = AppleArtworkNetworkAccess.lookupByDefault
    /// Artwork preparation keys that already ran to the end in this launch. A Wi-Fi/cellular or
    /// offline/online flip changes `artworkPreparationKey`; without this, every flip re-walked the
    /// palette of every album, rewrote the colour caches and refetched the album list.
    @State private var completedArtworkPreparations: Set<String> = []
    private var artworkPreparationKey: String? {
        guard let state = container?.serverState, let serverID = state.authenticatedAccountID else { return nil }
        let allowsCatalogPreparation = appleArtworkLookup && state.isOnline && !state.usesCellularQuality
        return "\(serverID)|\(state.accountRevision)|\(allowsCatalogPreparation)"
    }
    @AppStorage(AppleArtworkNetworkAccess.lockScreenMotionKey) private var lockScreenMotion = AppleArtworkNetworkAccess.lockScreenDefault
    @AppStorage(AppleArtworkNetworkAccess.cellularMotionKey) private var artworkOnCellular = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var lockScreenMotionEnabled: Bool {
        guard let server = container?.serverState else { return false }
        return appleArtworkLookup && lockScreenMotion && !reduceMotion && !PerformanceGovernor.shared.budget.isLowPowerMode
            && server.isOnline && (!server.isCellularConnection || artworkOnCellular) && !server.isNetworkConstrained
    }
    @AppStorage(ImmersiveArtworkSettings.forceKey) private var forceImmersiveArtwork = false
    @Environment(\.scenePhase) private var scenePhase
    /// True until the first activation, and again after each trip to the background.
    @State private var needsForegroundRefresh = true

    // Background handlers read these dependencies only after hopping to MainActor.
    @MainActor private static var _bgTaskService: WrappedPlaylistService?
    @MainActor private static var _bgTaskServerState: ServerState?
    /// Set once the container exists. Runs one library-preparation pass when iOS grants a
    /// background window, which is the only way a long cover pass can continue off-screen.
    @MainActor private static var _bgLibraryPreparation: (@MainActor () async -> Void)?
    @MainActor private static var _bgCacheMaintenance: (@MainActor () async -> Void)?

    init() {
        DiagnosticsBootstrap.start()
        DiagnosticsLifecycle.beginAppLaunch()
        RuntimeDiagnostics.mark(.appInit)
        // Start the battery / thermal policy before the first view body runs, so no frame is ever
        // rendered with the placeholder budget.
        PerformanceGovernor.shared.start()
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.wrappedUpdateTaskID, using: nil) { bgTask in
            guard let job = bgTask as? BGProcessingTask else {
                bgTask.setTaskCompleted(success: false)
                return
            }
            let completion = BackgroundTaskCompletion(job)
            let work = Task { @MainActor in
                defer { job.expirationHandler = nil }
                guard !Task.isCancelled, let service = LumaApp._bgTaskService,
                      let activeServerID = LumaApp._bgTaskServerState?.activeServer?.id.uuidString else {
                    completion.finish(success: false)
                    return
                }
                let outcome = await service.runYearlyPlaylistSyncIfNeeded(serverId: activeServerID, calendar: .current)
                Logger.wrapped.info("BGTask result: \(String(describing: outcome), privacy: .public)")
                guard completion.finish(success: !Task.isCancelled) else { return }
                Self.scheduleWrappedUpdate()
            }
            job.expirationHandler = {
                work.cancel()
                Logger.wrapped.warning("BGTask expired — rescheduling for tomorrow")
                Self.scheduleWrappedUpdate()
                completion.finish(success: false)
            }
        }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.libraryPreparationTaskID, using: nil) { bgTask in
            guard let job = bgTask as? BGProcessingTask else {
                bgTask.setTaskCompleted(success: false)
                Self.scheduleLibraryPreparation()
                return
            }
            // The pass is resumable (covers check the disk first), so an expiring window still
            // leaves the work in a consistent state; the next window picks up where this stopped.
            let completion = BackgroundTaskCompletion(job)
            let work = Task { @MainActor in
                defer { job.expirationHandler = nil }
                guard !Task.isCancelled, let prepare = LumaApp._bgLibraryPreparation else {
                    completion.finish(success: false)
                    Self.scheduleLibraryPreparation()
                    return
                }
                await prepare()
                completion.finish(success: !Task.isCancelled)
            }
            job.expirationHandler = {
                work.cancel()
                Self.scheduleLibraryPreparation()
                completion.finish(success: false)
            }
        }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.cacheMaintenanceTaskID, using: nil) { bgTask in
            guard let job = bgTask as? BGProcessingTask else {
                bgTask.setTaskCompleted(success: false)
                Self.scheduleCacheMaintenance()
                return
            }
            let completion = BackgroundTaskCompletion(job)
            let work = Task { @MainActor in
                defer { job.expirationHandler = nil }
                guard !Task.isCancelled, let maintain = LumaApp._bgCacheMaintenance else {
                    completion.finish(success: false)
                    Self.scheduleCacheMaintenance()
                    return
                }
                await maintain()
                guard completion.finish(success: !Task.isCancelled) else { return }
                Self.scheduleCacheMaintenance()
            }
            job.expirationHandler = {
                work.cancel()
                Self.scheduleCacheMaintenance()
                completion.finish(success: false)
            }
        }
    }

    // Must match `BGTaskSchedulerPermittedIdentifiers` in Info.plist.
    nonisolated private static let wrappedUpdateTaskID = "app.luma.wrapped.monthly-update"
    nonisolated private static let libraryPreparationTaskID = "app.luma.library.preparation"
    nonisolated private static let cacheMaintenanceTaskID = "app.luma.cache.maintenance"

    /// Submits one processing request; a refused submission is silently dropped.
    /// External power is never required.
    private static func submitProcessingRequest(_ identifier: String, needsNetwork: Bool, notBefore delay: TimeInterval) {
        let processingRequest = BGProcessingTaskRequest(identifier: identifier)
        processingRequest.requiresNetworkConnectivity = needsNetwork
        processingRequest.requiresExternalPower = false
        processingRequest.earliestBeginDate = Date(timeIntervalSinceNow: delay)
        try? BGTaskScheduler.shared.submit(processingRequest)
    }

    /// Asks iOS for a background window to keep a library-preparation pass going.
    ///
    /// Opportunistic by design: the system decides when (typically charging and idle) and for how
    /// long, so this is not "always running in the background" — it is "resumes when allowed".
    static func scheduleLibraryPreparation() {
        submitProcessingRequest(libraryPreparationTaskID, needsNetwork: true, notBefore: 60)
    }

    /// Daily retry of the Wrapped playlist sync.
    static func scheduleWrappedUpdate() {
        submitProcessingRequest(wrappedUpdateTaskID, needsNetwork: true, notBefore: 24 * 3600)
    }

    /// Opportunistic only: iOS decides whether and when this runs. The cache
    /// coordinator still refuses to touch files while playback has intent.
    static func scheduleCacheMaintenance() {
        submitProcessingRequest(cacheMaintenanceTaskID, needsNetwork: false, notBefore: 6 * 3600)
    }

    private var replayTaskKey: String {
        let state = container?.serverState
        return [state?.activeServer?.replayProfile ?? "", String(AppForeground.shared.isVisible),
                String(state?.isOnline == true && state?.isServerReachable == true), String(replayEnabled)].joined(separator: "|")
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let readyContainer = container {
                    RootView()
                        .onAppear {
                            RuntimeDiagnostics.mark(.rootAppeared)
                            DiagnosticsLifecycle.finishColdStart()
                        }
                        .accessibilityIdentifier("luma.content")
                        // .toastOverlay() must be the INNERMOST modifier: a toast pill now renders a
                        // CoverArtView, which reads @Environment(ArtworkImageCache.self) / appContainer.
                        // An overlay's content only inherits environments applied AFTER the overlay
                        // modifier (envs applied to the primary content below it do NOT reach the
                        // overlay's own view). So the env injections must sit below .toastOverlay().
                        .toastOverlay()
                        .environment(\.appContainer, readyContainer)
                        .environment(readyContainer.dominantColorExtractor)
                        .environment(readyContainer.artworkImageCache)
                        .modelContainer(readyContainer.modelContainer)
                        .environment(readyContainer.toastService)
                        .environment(chromeAppearance)
                } else if let bootFailureMessage {
                    StoreRecoveryView(
                        details: bootFailureMessage,
                        retry: {
                            self.bootFailureMessage = nil
                            bootAttempt += 1
                        },
                        reset: {
                            ModelContainer.resetAllLumaStores()
                            self.bootFailureMessage = nil
                            bootAttempt += 1
                        }
                    )
                } else {
                    ProgressView()
                        .controlSize(.large)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color("LaunchBackground").ignoresSafeArea())
                }
            }
            .modifier(NativeSearchLifecycle(container: container))
            .onReceive(NotificationCenter.default.publisher(for: .lumaDownloadCompleted)) { _ in
                container?.artworkImageCache.localArtworkMayHaveChanged()
                container?.streamingCacheMaintenance.scheduleIfNeeded()
            }
            .environment(\.locale, appLocale)
            .onAppear {
            }
            .task(id: bootAttempt) {
                #if DEBUG
                // Hosted unit tests construct isolated containers themselves. Starting the real
                // app here opens personal stores/network sessions and competes with audio tests.
                if NSClassFromString("XCTestCase") != nil {
                    #if os(iOS) && !targetEnvironment(simulator)
                    // Auto-lock interrupts the real audio session during long device test runs.
                    UIApplication.shared.isIdleTimerDisabled = true
                    #endif
                    return
                }
                #endif
                if container != nil { return }
                // Let the boot ProgressView paint for one frame before heavy MainActor init.
                await Task.yield()

                Task.detached(priority: .utility) { ColorCache.prewarm() }
                LyricsTranslationSettings.registerDefaults()
                AppleMusicSettings.registerDefaults()
                AppBootGate.reset()
                Logger.boot.notice("🟡 AppContainer init start")
                let newContainer: AppContainer
                do {
                    #if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("--luma-ui-testing"),
                       ProcessInfo.processInfo.arguments.contains("--luma-reset-onboarding") {
                        UserDefaults.standard.set(false, forKey: "onboardingComplete")
                        UserDefaults.standard.set(false, forKey: "luma.onboarding.pendingWelcome")
                        UserDefaults.standard.removeObject(forKey: AppIntroductionVersion.storageKey)
                    }
                    #endif
                    newContainer = try AppContainer(
                        inMemory: ProcessInfo.processInfo.arguments.contains("--luma-ui-testing")
                    )
                } catch {
                    Logger.boot.error(
                        "AppContainer init failed; stores were preserved: \(error.logSummary, privacy: .public)"
                    )
                    bootFailureMessage = error.localizedDescription
                    return
                }

                // Publish immediately so RootView can replace the solid boot screen with its loader
                // while setup / persisted-server load continue.
                container = newContainer
                newContainer.connectWatch(appDelegate.watchConnection)
                MemoryFootprintProbe.report("container_published")
                // Fill the favorite snapshot off the main actor, so the first grid's star checks are
                // set lookups instead of a database read on the main thread.
                Task(priority: .utility) { await newContainer.favoriteStore.warmUpIfNeeded() }
                // Grants a background window that runs one preparation pass, so a long cover sync
                // can continue off-screen when iOS allows it.
                LumaApp._bgLibraryPreparation = {
                    guard newContainer.serverState.authenticatedAccountID != nil else {
                        if newContainer.serverState.isLoadingPersistedState {
                            LumaApp.scheduleLibraryPreparation()
                        }
                        return
                    }
                    newContainer.libraryIndexService.ensureIndexed(using: newContainer.libraryService)
                    // Cover completion is independent of the server's track-count change check.
                    if BulkArtworkPreference.isEnabled,
                       !newContainer.albumCoverPreloadService.state.isComplete,
                       !newContainer.albumCoverPreloadService.lastPassEndedWithFailures {
                        await newContainer.albumCoverPreloadService.downloadAllCovers(resumeDeferred: false)
                    }
                    guard !Task.isCancelled else { return }
                    await newContainer.libraryPreparationService.prepareIfLibraryChanged(
                        serverService: newContainer.serverService,
                        libraryService: newContainer.libraryService,
                        indexService: newContainer.libraryIndexService,
                        coverPreload: newContainer.albumCoverPreloadService
                    )
                }
                LumaApp._bgCacheMaintenance = {
                    guard !Task.isCancelled else { return }
                    _ = await newContainer.streamingCacheMaintenance.runIfNeeded()
                }
                LumaApp.scheduleCacheMaintenance()
                Logger.boot.notice("🟡 container published (UI can leave solid launch screen)")

                Logger.boot.notice("🟡 setup() start")
                async let playerWiring: Void = newContainer.setup()
                newContainer.networkMonitor.start(serverState: newContainer.serverState) { [player = newContainer.playerService] path in
                    await player.handleNetworkPathChange(path)
                }
                newContainer.serverReachabilityMonitor.start()
                Logger.boot.notice("🟡 loadPersistedState() start")
                await newContainer.serverService.loadPersistedState()
                #if DEBUG && targetEnvironment(simulator)
                if ProcessInfo.processInfo.arguments.contains("--luma-ui-testing"),
                   ProcessInfo.processInfo.arguments.contains("--luma-seed-lyrics-fixture") {
                    // The lyrics UI test starts past onboarding; the listening
                    // journey test covers the real sign-in interaction separately.
                    do {
                        try await newContainer.serverService.addServer(displayName: "UI fixture",
                            baseURL: "http://127.0.0.1:18765", username: "fixture", password: "fixture", customHeaders: [:])
                        newContainer.libraryPreparationService.deferPresentation()
                        UserDefaults.standard.set(true, forKey: "onboardingComplete")
                        UserDefaults.standard.set(AppIntroductionVersion.current, forKey: AppIntroductionVersion.storageKey)
                    } catch {
                        Logger.boot.error("UI fixture setup failed: \(error.logSummary, privacy: .public)")
                    }
                }
                #endif
                await newContainer.albumCoverPreloadService.restoreCompletedInventory()
                if let downloads = newContainer.downloadService as? DownloadService,
                   !ProcessInfo.processInfo.arguments.contains("--luma-ui-testing") {
                    LumaBackgroundDownloads.shared.setRecoveryHandler { [weak downloads] in
                        await downloads?.recoverBackgroundDownloads()
                    }
                    Task(priority: .utility) { await downloads.recoverBackgroundDownloads() }
                }
                await playerWiring
                SiriBootGate.markReady()
                Logger.boot.notice("🟡 loadPersistedState() done — activeServer = \(String(describing: newContainer.serverState.activeServer?.baseURL), privacy: .private)")

                // Warm Keychain + SwiftSonic client before Home's first shelf fetch.
                if newContainer.serverState.authenticatedAccountID != nil {
                    await newContainer.serverService.preWarmClient()
                    await newContainer.nowPlayingBackgroundPreparation.prepare(using: newContainer)
                }

                // No Home tab yet (onboarding / no server) — don't hold deferred work for the full timeout.
                if newContainer.serverState.authenticatedAccountID == nil {
                    AppBootGate.markHomeReady()
                }

                // Session restore waits for Home's first list so it doesn't compete for the Subsonic client.
                Task(priority: .utility) {
                    await AppBootGate.waitForHome()
                    let restoreTrace = DiagnosticsCenter.shared.begin(.restoreSession)
                    Logger.boot.notice("🟡 restoreSession() start")
                    await newContainer.playerService.restoreSession()
                    restoreTrace.finish(Task.isCancelled ? .cancelled : .success)
                    Logger.boot.notice("🟡 restoreSession() done")
                }
                // Warm the Siri catalog (song store + Spotlight) once per server so the
                // first Siri request after install/login can resolve "this song" / artists
                // / playlists instead of failing with "couldn't get the data to process".
                Task(priority: .background) {
                    await AppBootGate.waitForHome()
                    guard newContainer.serverState.authenticatedAccountID != nil else { return }
                    if #available(iOS 27.0, macOS 27.0, *) {
                        await newContainer.warmSiriLibrary()
                    }
                }
                Task(priority: .utility) {
                    AppContainer.invalidateCoverArtCacheIfNeeded(artworkCache: newContainer.artworkImageCache)
                    AppContainer.sweepLegacyCoverArtFiles()
                    await AppContainer.migrateAudioExtensionsIfNeeded(
                        modelContainer: newContainer.modelContainer,
                        cacheService: newContainer.cacheService
                    )
                    await AppContainer.migrateM4AFaststartIfNeeded(modelContainer: newContainer.modelContainer)
                    await collectOrphanedCoverArt(in: newContainer)
                }
                Task(priority: .background) {
                    await AppBootGate.waitForHome()
                    await refreshWrappedPlaylists(for: newContainer)
                    await newContainer.widgetSyncService.fullSync()
                }
                LumaApp._bgTaskService = newContainer.wrappedPlaylistService
                LumaApp._bgTaskServerState = newContainer.serverState
                Self.scheduleWrappedUpdate()
            }
            .onReceive(NotificationCenter.default.publisher(for: .lumaServerCredentialsChanged)) { _ in
                guard let c = container else { return }
                Task { await c.invalidateAPIClientsAfterCredentialChange() }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                // Tell the budget first: it stops heavy artwork analysis and beat visuals while the
                // caches below are being trimmed.
                PerformanceGovernor.shared.handleMemoryPressure()
                guard let c = container else { return }
                c.artworkImageCache.clearCache()
                LumaFlowResources.shared.purge()
                Task {
                    await c.libraryService.trimDetailCaches()
                    await c.playlistService.trimCaches()
                    await c.externalArtworkCache.clearMemoryCache()
                    await ExternalArtworkCache.appleCatalog.clearMemoryCache()
                    await AppleImmersiveImageLoader.shared.clearMemory()
                    await c.nowPlayingService.clearArtworkCache()
                }
            }
            .task(id: replayTaskKey) {
                guard AppForeground.shared.isVisible, let c = container, let account = c.serverState.activeServer,
                      c.serverState.isOnline, c.serverState.isServerReachable else { return }
                // Replay sync is background maintenance; do not compete with the
                // first remote audio frame on a cold restore. Session restoration
                // publishes its playback intent slightly after launch, so give it
                // a short grace before checking the first-audio gate.
                try? await Task.sleep(for: .milliseconds(2_000))
                guard !Task.isCancelled else { return }
                await PlaybackStartupGate.waitForFirstAudio(c.playerState)
                guard !Task.isCancelled else { return }
                try? await c.replayHistory.flushIfOnline(account)
                while replayEnabled && !Task.isCancelled {
                    if !ProcessInfo.processInfo.isLowPowerModeEnabled && !c.serverState.isLimitedNetwork {
                        _ = await c.replayHistory.sync(minimumInterval: 600)
                    }
                    do { try await Task.sleep(for: .seconds(600)) } catch { return }
                }
            }
            .task(id: artworkPreparationKey, priority: .background) {
                guard let key = artworkPreparationKey else { return }
                // A finished pass with catalog preparation also covers the same account without it.
                let withCatalog = key.hasSuffix("|false") ? String(key.dropLast(6)) + "|true" : key
                guard !completedArtworkPreparations.contains(key),
                      !completedArtworkPreparations.contains(withCatalog) else { return }
                if await container?.prepareAlbumArtworkAfterLaunch() == true, !Task.isCancelled {
                    completedArtworkPreparations.insert(key)
                }
            }
            .task(id: container?.serverState.isOnline) {
                guard let c = container, c.serverState.isOnline else { return }
                await c.listenBrainzService.flushOfflineQueue()
            }
            // Same recovery, for the case `isOnline` never changes: the device kept its route but the
            // *server* went away and came back (restart, VPN re-dial, DNS flapping).
            .task(id: container?.serverState.canUseServer) {
                guard let c = container, c.serverState.canUseServer else { return }
                await c.playerService.handleNetworkRestored()
            }
            .task(id: "\(AppForeground.shared.isVisible)-\(container?.serverState.accountRevision ?? 0)") {
                guard AppForeground.shared.isVisible, let c = container else { return }
                // No timer: this runs on activation and is gated by the cache's
                // six-hour due date. Playback intent is checked again inside.
                c.streamingCacheMaintenance.scheduleIfNeeded()
                // Heals widget covers that were not available when they were first needed.
                await AppBootGate.waitForHome()
                await c.widgetSyncService.fullSync()
            }
        }
        .onChange(of: lockScreenMotionEnabled) { _, _ in
            guard #available(iOS 26.0, *) else { return }
            Task { await container?.nowPlayingService.refreshArtworkPresentation() }
        }
        .onChange(of: container?.serverState.artworkNetworkRevision) { _, _ in
            guard #available(iOS 26.0, *), lockScreenMotionEnabled else { return }
            Task { await container?.nowPlayingService.refreshArtworkPresentation() }
        }
        .onChange(of: appleArtworkLookup) { _, _ in
            Task { await container?.nowPlayingService.refreshArtworkPresentation() }
        }
        .onChange(of: forceImmersiveArtwork) { _, _ in
            Task { await container?.nowPlayingService.refreshArtworkPresentation() }
        }
        .onChange(of: container?.artworkImageCache.allowsNetworkDownloads) { _, allowed in
            guard let c = container else { return }
            if allowed != true { c.albumCoverPreloadService.pauseAutomaticDownloads() }
            else { c.albumCoverPreloadService.resumeArtworkAfterNetworkChange() }
        }
        .onChange(of: scenePhase) { (oldPhase: ScenePhase, newPhase: ScenePhase) in
            let playing = container?.playerState.playbackState == .playing
            let intent = container?.playerState.playbackState.hasPlaybackIntent ?? false
            let position = container?.playerState.position ?? 0
            Logger.boot.notice("[SCENE] run=\(RuntimeDiagnostics.sessionID, privacy: .public) phase=\(String(describing: oldPhase), privacy: .public)->\(String(describing: newPhase), privacy: .public) playing=\(playing, privacy: .public) playback_intent=\(intent, privacy: .public) position_s=\(position, format: .fixed(precision: 2), privacy: .public)")
            // Foreground/background drives most of the budget (animated chrome, beat visuals,
            // prefetch). Only `.background` counts as "not active": on macOS a momentarily
            // unfocused window (or a focused mini player next to a hidden main window) must not
            // stop the other window's motion, and on iOS the per-view `scenePhase == .active`
            // checks still pause during a Control Center peek.
            PerformanceGovernor.shared.setAppActive(newPhase != .background)
            guard let c = container else { return }
            // The reachability poll is pointless while suspended, and a resume should re-ping before
            // the server-backed tabs redraw rather than show a stale "unreachable" state.
            c.serverReachabilityMonitor.isAppActive = newPhase != .background
            if newPhase == .background {
                c.quickConnectCoordinator.appDidEnterBackground()
            } else if newPhase == .active {
                c.quickConnectCoordinator.appDidBecomeActive()
            }
            let isWarmStart = oldPhase == .background
            switch newPhase {
            case .active:
                if isWarmStart { DiagnosticsLifecycle.beginWarmStart() }
                // Recover audio first (screenshot / app-switch crackle).
                Task(priority: .userInitiated) {
                    await c.playerService.handleAppBecameActive()
                    // CR-01: re-enable skip/previous after sleep so CarPlay / lock screen respond.
                    await c.nowPlayingService.reassertRemoteCommands()
                    if isWarmStart {
                        DiagnosticsLifecycle.finishWarmStart(result: Task.isCancelled ? .cancelled : .success)
                    }
                }
                // A look at the app switcher changes nothing outside the app, and
                // reapplying settings and server state would redraw open pages.
                guard needsForegroundRefresh else { return }
                needsForegroundRefresh = false
                Task(priority: .utility) {
                    await (c.downloadService as? DownloadService)?.recoverBackgroundDownloads()
                }
                if c.serverState.authenticatedAccountID != nil, !c.albumCoverPreloadService.state.isComplete {
                    c.albumCoverPreloadService.reconcileChangedCovers()
                }
                Task(priority: .utility) {
                    await c.serverReachabilityMonitor.checkNow()
                }
                Task(priority: .utility) {
                    let previousRG = c.replayGainSettings.config
                    let previousCF = c.crossfadeSettings.effectiveConfig(
                        blendingBlocked: c.streamingSettings.blocksTrackBlending)
                    let previousGapless = c.gaplessSettings.config
                    let previousMaxBytes = c.cacheSettings.maxCacheBytes
                    c.streamingSettings.reloadFromDefaults()
                    c.cacheSettings.reloadFromDefaults()
                    c.replayGainSettings.reloadFromDefaults()
                    c.crossfadeSettings.reloadFromDefaults()
                    c.gaplessSettings.reloadFromDefaults()
                    LyricsTranslationSettings.shared.reloadFromDefaults()
                    AppleMusicSettings.shared.reloadFromDefaults()
                    MusicHapticsController.shared.refresh()
                    ShareSettings.shared.reloadFromDefaults()
                    if c.cacheSettings.maxCacheBytes != previousMaxBytes {
                        await c.cacheService.setMaxBytes(c.cacheSettings.maxCacheBytes)
                    }
                    if c.replayGainSettings.config != previousRG {
                        await c.playerService.replayGainSettingsDidChange()
                    }
                    if c.crossfadeSettings.effectiveConfig(
                        blendingBlocked: c.streamingSettings.blocksTrackBlending) != previousCF {
                        await c.playerService.crossfadeSettingsDidChange()
                    }
                    if c.gaplessSettings.config != previousGapless {
                        await c.playerService.gaplessSettingsDidChange()
                    }
                }
            case .inactive:
                // Control Center / switcher peek — do not schedule engine health-checks.
                Task(priority: .utility) {
                    await c.playerService.handleAppWillResignActive()
                }
            case .background:
                needsForegroundRefresh = true
                // Position-only, off the hot path. Encoding the full queue here used to hitch
                // audio whenever the user switched apps (SwiftData + JSON on the main actor).
                Task(priority: .utility) {
                    await c.playerService.handleAppDidEnterBackground()
                    await c.playerService.saveCurrentPosition()
                }
                // A paused app is suspended, and iOS ends the largest suspended
                // apps first. Ending Luma also removes its Lock Screen player, so
                // give back the artwork memory that disk can supply again.
                if c.playerState.playbackState != .playing {
                    c.artworkImageCache.clearCache()
                    LumaFlowResources.shared.purge()
                    Task(priority: .utility) {
                        await c.libraryService.trimDetailCaches()
                        await c.externalArtworkCache.clearMemoryCache()
                    }
                }
                Logger.session.debug("App backgrounded — position checkpoint")
            default:
                break
            }
        }
        // iPadOS menu bar and hardware keyboard: Playback menu and View-menu sections.
        .commands { LumaCommands(container: container) }
    }

    private var appLocale: Locale {
        _ = appLanguageCode
        return AppUILanguage.locale
    }

    // MARK: - Cover art garbage collection

    /// Deletes cached covers that no offline album, track, playlist or pin still points at.
    @MainActor
    private func collectOrphanedCoverArt(in appContainer: AppContainer) async {
        // Four unfiltered fetches hydrate every offline album, track, playlist and pin. On a large
        // offline library that is a multi-hundred-millisecond SwiftData read, and it used to run on
        // `mainContext` during cold start. A private context off the MainActor reads the same rows.
        let collector = CoverArtReferenceCollector(modelContainer: appContainer.modelContainer)
        let stillReferenced = await collector.referencedCoverArtIDs()
        await appContainer.downloadService.garbageCollectOrphanedCovers(referencedIds: stillReferenced)
    }

    // MARK: - Wrapped update

    /// Cold-start pass: roll over the year if needed, then sync this year's playlist.
    @MainActor
    private func refreshWrappedPlaylists(for appContainer: AppContainer) async {
        guard let activeServerID = appContainer.serverState.activeServer?.id.uuidString else { return }
        let wrapped = appContainer.wrappedPlaylistService
        await wrapped.handleYearTransitionIfNeeded(serverId: activeServerID, calendar: .current)
        let outcome = await wrapped.runYearlyPlaylistSyncIfNeeded(serverId: activeServerID, calendar: .current)
        Logger.wrapped.info("Cold start result: \(String(describing: outcome), privacy: .public)")
    }
}

private struct StoreRecoveryView: View {
    let details: String
    let retry: () -> Void
    let reset: () -> Void

    @State private var isShowingResetConfirmation = false

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "externaldrive.badge.exclamationmark")
                .font(.system(size: 42, weight: .semibold))
                .foregroundStyle(LumaColors.accent)

            Text("Luma couldn’t open its local library")
                .font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)

            Text("Your data has not been deleted. Check available disk space, then try again. Reset only if the problem continues after you have made a backup.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 520)

            Text(details)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(4)
                .textSelection(.enabled)
                .frame(maxWidth: 520)

            HStack(alignment: .center, spacing: 12) {
                Button("Retry", action: retry)
                    .buttonStyle(.borderedProminent)

                Button("Reset Local Database", role: .destructive) {
                    isShowingResetConfirmation = true
                }
                .buttonStyle(BorderedButtonStyle())
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color("LaunchBackground").ignoresSafeArea())
        .accessibilityIdentifier("luma.storage-recovery")
        .alert("Reset local database?", isPresented: $isShowingResetConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Reset", role: .destructive, action: reset)
        } message: {
            Text("This permanently deletes Luma’s local index, favorites, listening history, and download records. Server credentials stored in Keychain are not deleted.")
        }
    }
}

// MARK: - Cover art references

/// Reads the cover IDs still referenced by offline audio and pins for cover-art garbage collection.
///
/// The four fetches hydrate every downloaded album, track, playlist and pin row, so they run on a
/// private background context instead of `modelContainer.mainContext`. No `@Model` escapes this
/// actor; only the resulting `Set<String>` does.
private actor CoverArtReferenceCollector {
    private let modelContainer: ModelContainer

    init(modelContainer: ModelContainer) { self.modelContainer = modelContainer }

    func referencedCoverArtIDs() -> Set<String> {
        let context = ModelContext(modelContainer)
        // A failed fetch contributes nothing rather than aborting the whole collection.
        let albums = (try? context.fetch(FetchDescriptor<DownloadedAlbum>())) ?? []
        let tracks = (try? context.fetch(FetchDescriptor<DownloadedTrack>())) ?? []
        let playlists = (try? context.fetch(FetchDescriptor<DownloadedPlaylist>())) ?? []
        let pins = (try? context.fetch(FetchDescriptor<PinnedItem>())) ?? []
        var covers = Set(albums.compactMap { $0.coverArtId })
        covers.formUnion(tracks.compactMap { $0.coverArtId })
        covers.formUnion(playlists.compactMap { $0.coverArtId })
        covers.formUnion(pins.compactMap { $0.coverArtId })
        return covers
    }
}

/// Reports a background task's end exactly once, from whichever side gets there first: the work
/// finishing, or the system's expiration handler. Expiry has to report straight away; waiting for
/// the work to notice its cancellation can overrun the window, and iOS then terminates the app and
/// grants it fewer background windows afterwards.
nonisolated private final class BackgroundTaskCompletion: Sendable {
    private let reported = Mutex(false)
    private let task: BGTask

    init(_ task: BGTask) {
        self.task = task
    }

    /// Returns whether this call was the one that reported.
    @discardableResult
    func finish(success: Bool) -> Bool {
        let first = reported.withLock { done in
            defer { done = true }
            return !done
        }
        if first { task.setTaskCompleted(success: success) }
        return first
    }
}
