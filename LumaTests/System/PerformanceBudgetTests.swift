// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Testing
import Foundation
@testable import Luma

/// The battery / thermal policy is a pure function, so it is tested as one: no device, no
/// `ProcessInfo` stubbing, no timing. `ThermalHysteresis` takes an injected clock for the same
/// reason.
@Suite("PerformanceBudget")
struct PerformanceBudgetTests {
    @Test func artworkInventoryPollingBacksOffUnderResourcePressure() {
        #expect(budget().artworkInventoryInterval == .seconds(2))
        for constrained in [budget(lowPower: true), budget(active: false),
                            budget(thermal: .serious), budget(memory: true)] {
            #expect(constrained.artworkInventoryInterval == .seconds(5))
        }
    }
    @Test func warmArtworkSlowsWithoutDisablingLyricsOrGapless() {
        let normal = budget()
        let warm = budget(thermal: .fair)
        #expect(normal.allowsArtworkMotion)
        #expect(warm.allowsArtworkMotion)
        #expect(warm.artworkFramesPerSecond < normal.artworkFramesPerSecond)
        #expect(warm.allowsGaplessPrebuffer)
        #expect(warm.lyricsTickIntervalNs(karaokePlayback: true) <= 50_000_000)
        #expect(!budget(lowPower: true).allowsArtworkMotion)
        #expect(budget(lowPower: true).allowsBeatVisuals)
        #expect(budget(lowPower: true).artworkFramesPerSecond < normal.artworkFramesPerSecond)
        #expect(!budget(active: false).allowsArtworkMotion)
        #expect(!budget(memory: true).allowsArtworkMotion)
    }

    @Test func flowBackgroundRespectsPowerAndAccessibility() {
        let normal = budget()
        let lowPower = budget(lowPower: true)
        func pulse(visible: Bool = true, animated: Bool = true, bass: Bool = true, playing: Bool = true,
                   reduceMotion: Bool = false, _ b: PerformanceBudget) -> Bool {
            LumaFlowPolicy.pulseEnabled(visible: visible, animatedSetting: animated, bassSetting: bass,
                                        isPlaying: playing, reduceMotion: reduceMotion, budget: b)
        }
        #expect(LumaFlowPolicy.motionEnabled(visible: true, animatedSetting: true, reduceMotion: false, budget: normal))
        #expect(pulse(normal))
        // Low Power Mode is an explicit request to save energy: no ambient motion and
        // no bass analysis (a deliberate change from the previous material).
        #expect(!LumaFlowPolicy.motionEnabled(visible: true, animatedSetting: true, reduceMotion: false, budget: lowPower))
        #expect(!pulse(lowPower))
        // Every other opt-out stops the analysis too.
        #expect(!pulse(reduceMotion: true, normal))
        #expect(!pulse(visible: false, normal))
        #expect(!pulse(playing: false, normal))
        #expect(!pulse(animated: false, normal))
        #expect(!pulse(bass: false, normal))
        #expect(!LumaFlowPolicy.motionEnabled(visible: true, animatedSetting: true, reduceMotion: true, budget: normal))
        // Pacing: 60 fps only while kicks must land on time.
        #expect(LumaFlowPolicy.framesPerSecond(pulse: true, budget: normal) == 30)
        #expect(LumaFlowPolicy.framesPerSecond(pulse: false, budget: normal) == 20)
        #expect(LumaFlowPolicy.framesPerSecond(pulse: false, budget: lowPower) == 15)
        #expect(LumaFlowPolicy.crossfadeFramesPerSecond(base: 20) == 60)
        #expect(LumaFlowPolicy.crossfadeFramesPerSecond(base: 15) == 30)
    }

    @Test func auxiliaryStreamFollowsTheVisibleBeatPolicy() {
        // Gapless AVPlayer has no audible-item tap. Keep the real PCM decoder alive
        // whenever the visible pulse is allowed, including Low Power and fair heat.
        #expect(budget().allowsAuxiliaryStreamingDecoder)
        #expect(budget(lowPower: true).allowsAuxiliaryStreamingDecoder)
        #expect(budget(thermal: .fair).allowsAuxiliaryStreamingDecoder)
        for limited in [budget(thermal: .serious), budget(thermal: .critical),
                        budget(active: false), budget(memory: true),
                        budget(reduceMotion: true)] {
            #expect(!limited.allowsAuxiliaryStreamingDecoder)
        }
    }

    @Test func automaticTransfersYieldBeforePlaybackOrExplicitDownloads() {
        for constrained in [budget(lowPower: true),
                            budget(thermal: .serious), budget(memory: true)] {
            #expect(!constrained.allowsAutomaticMediaDownloads)
            #expect(constrained.maximumConcurrentDownloads == 1)
        }
        #expect(budget(active: false).allowsAutomaticMediaDownloads)
        #expect(budget(thermal: .fair).allowsAutomaticMediaDownloads)
        #expect(budget(active: false).maximumConcurrentDownloads == 1)
        #expect(budget().allowsAutomaticMediaDownloads)
        #expect(budget().maximumConcurrentDownloads == 3)
        #expect(budget(lowPower: true).allowsGaplessPrebuffer)
        #expect(budget(active: false).allowsGaplessPrebuffer)
    }
    @Test func lyricScrollMotionRemainsAvailableInLowPowerMode() {
        #expect(budget(lowPower: true).allowsLyricScrollMotion)
        #expect(!budget(lowPower: true, reduceMotion: true).allowsLyricScrollMotion)
        #expect(!budget(thermal: .serious).allowsLyricScrollMotion)
        #expect(!budget(active: false).allowsLyricScrollMotion)
    }
    @Test func overflowingTitlesKeepScrollingWhileTheLibraryPrepares() {
        #expect(budget(libraryPreparing: true).allowsTitleMarquee)
        #expect(budget(lowPower: true).allowsTitleMarquee)
        #expect(!budget(reduceMotion: true).allowsTitleMarquee)
        #expect(!budget(thermal: .serious).allowsTitleMarquee)
        #expect(!budget(active: false).allowsTitleMarquee)
    }
    @Test func libraryPreparationYieldsDecorativeWorkFirst() {
        let preparing = budget(libraryPreparing: true)
        #expect(!preparing.allowsDecorativeMotion)
        #expect(!preparing.allowsArtworkMotion)
        #expect(!preparing.allowsBeatVisuals)
        #expect(!preparing.allowsArtworkPrefetch)
        // The pass must not take away listening or reading.
        #expect(preparing.allowsLyricScrollMotion)
        #expect(preparing.allowsGaplessPrebuffer)
        #expect(preparing.liquidGlassAllowed)
        #expect(preparing.allowsHeavyColorAnalysis)
    }

    @Test func flowRendererStopsOnPagesThatHideIt() {
        #expect(LumaFlowVisibility.showsFlow(surface: .player, immersiveSleeve: false))
        #expect(!LumaFlowVisibility.showsFlow(surface: .player, immersiveSleeve: true))
        #expect(LumaFlowVisibility.showsFlow(surface: .lyrics, immersiveSleeve: true))
        #expect(LumaFlowVisibility.showsFlow(surface: .queue, immersiveSleeve: false))
        #expect(LumaFlowVisibility.showsFlow(surface: .queue, immersiveSleeve: true))
        #expect(LumaFlowVisibility.isPresented(surface: .player, waitsForCover: false, immersiveSleeve: false))
        #expect(!LumaFlowVisibility.isPresented(surface: .player, waitsForCover: true, immersiveSleeve: false))
        #expect(!LumaFlowVisibility.isPresented(surface: .player, waitsForCover: false, immersiveSleeve: true))
        #expect(LumaFlowVisibility.isPresented(surface: .queue, waitsForCover: false, immersiveSleeve: false))
        #expect(LumaFlowVisibility.isPresented(surface: .lyrics, waitsForCover: false, immersiveSleeve: true))
    }
    @Test func lyricFrameBudgetBacksOffWithoutChangingTiming() {
        #expect(budget().lyricsRenderInterval == 1.0 / 60)
        for constrained in [budget(lowPower: true), budget(thermal: .fair), budget(thermal: .serious), budget(memory: true)] {
            #expect(constrained.lyricsRenderInterval == 1.0 / 30)
        }
        #expect(budget(active: false).lyricsRenderInterval == 1)
    }

    private func budget(
        thermal: ThermalPressure = .nominal,
        lowPower: Bool = false,
        active: Bool = true,
        reduceMotion: Bool = false,
        memory: Bool = false,
        libraryPreparing: Bool = false,
        glassOverride: Bool = false
    ) -> PerformanceBudget {
        .make(
            thermalPressure: thermal,
            isLowPowerMode: lowPower,
            isAppActive: active,
            reduceMotion: reduceMotion,
            isMemoryPressured: memory,
            isLibraryPreparing: libraryPreparing,
            liquidGlassOverride: glassOverride
        )
    }

    @Test("A cool, foreground, full-power device keeps every optional feature")
    func nominalKeepsFeatures() {
        let b = budget()
        #expect(b.allowsDecorativeMotion)
        #expect(b.allowsBeatVisuals)
        #expect(b.allowsHeavyColorAnalysis)
        #expect(b.allowsArtworkPrefetch)
        #expect(b.artworkPrefetchBatchSize == 3)
        #expect(b.artworkPrefetchPause == nil)
        #expect(b.meshFrameInterval == 1.0 / 12.0)
        #expect(b.beatPublishInterval == 1.0 / 30)
        #expect(b.lyricsTickIntervalNs(karaokePlayback: true) == 33_333_333)
        #expect(b.lyricsTickIntervalNs(karaokePlayback: false) == 100_000_000)
        #expect(!b.prefersCheapChrome)
        // Gapless pre-buffering is a core playback behaviour, so it stays on here.
        #expect(b.allowsGaplessPrebuffer)
    }

    @Test("Low Power Mode sheds motion, analysis and prefetch speed")
    func lowPowerDegrades() {
        let b = budget(lowPower: true)
        #expect(!b.allowsDecorativeMotion)
        #expect(b.allowsBeatVisuals)
        #expect(!b.allowsHeavyColorAnalysis)
        #expect(b.artworkPrefetchBatchSize == 1)
        #expect(b.artworkPrefetchPause != nil)
        #expect(b.beatPublishInterval == 1.0 / 15)
        #expect(b.meshFrameInterval == 1.0 / 8.0)
        #expect(b.lyricsTickIntervalNs(karaokePlayback: true) == 50_000_000)
        #expect(b.lyricsTickIntervalNs(karaokePlayback: false) == 150_000_000)
        #expect(!b.prefersCheapChrome)
        // Deliberate: Low Power Mode must not cost the user gapless playback (it is a listening
        // behaviour, not decoration) — the bridge usually reads an already-cached file.
        #expect(b.allowsGaplessPrebuffer)
    }

    @Test("Thermal pressure escalates only when the device is throttling")
    func thermalEscalation() {
        let fair = budget(thermal: .fair)
        // `fair` is "warm, still fine": visuals stay, background work slows down.
        #expect(fair.allowsDecorativeMotion)
        #expect(fair.allowsBeatVisuals)
        #expect(!fair.allowsHeavyColorAnalysis)
        #expect(fair.artworkPrefetchBatchSize == 2)
        #expect(fair.artworkFramesPerSecond < budget().artworkFramesPerSecond)
        #expect(fair.beatPublishInterval > budget().beatPublishInterval)
        #expect(fair.lyricsTickIntervalNs(karaokePlayback: true) > budget().lyricsTickIntervalNs(karaokePlayback: true))

        let serious = budget(thermal: .serious)
        #expect(!serious.allowsDecorativeMotion)
        #expect(!serious.allowsBeatVisuals)
        #expect(!serious.allowsHeavyColorAnalysis)
        // Prefetch is paced, not stopped: a long download still finishes, just gently.
        #expect(serious.artworkPrefetchBatchSize == 1)
        #expect(serious.artworkPrefetchPause != nil)
        #expect(serious.allowsArtworkPrefetch)

        let critical = budget(thermal: .critical)
        #expect(!critical.allowsDecorativeMotion)
        #expect(!critical.allowsArtworkPrefetch)
        #expect(critical.artworkPrefetchPause != nil)
        // Pre-buffering the next track is exactly what a thermally critical device must not do.
        #expect(!critical.allowsGaplessPrebuffer)
    }

    @Test("Background stops decoration but preserves continuous audio")
    func backgroundIsFree() {
        let b = budget(active: false)
        #expect(!b.allowsDecorativeMotion)
        #expect(!b.allowsBeatVisuals)
        #expect(!b.allowsHeavyColorAnalysis)
        #expect(!b.allowsArtworkPrefetch)
        #expect(b.prefersCheapChrome)
        #expect(b.playbackProgressInterval == .seconds(1))
        #expect(b.lyricsTickIntervalNs(karaokePlayback: true) == 1_000_000_000)
        #expect(b.allowsGaplessPrebuffer)
    }

    @Test("Reduce Motion removes decoration but not background work")
    func reduceMotionKeepsBackgroundWork() {
        let b = budget(reduceMotion: true)
        #expect(!b.allowsDecorativeMotion)
        #expect(!b.allowsBeatVisuals)
        // A user preference must not silently disable downloads or themes.
        #expect(b.allowsHeavyColorAnalysis)
        #expect(b.allowsArtworkPrefetch)
        #expect(b.artworkPrefetchBatchSize == 3)
    }

    @Test("Memory pressure stops the heaviest work first")
    func memoryPressureDegradesHeavyWork() {
        let b = budget(memory: true)
        #expect(!b.allowsHeavyColorAnalysis)
        #expect(!b.allowsBeatVisuals)
        #expect(!b.allowsArtworkPrefetch)
        // Decoration is cheap compared to a re-analysis; it stays.
        #expect(b.allowsDecorativeMotion)
        #expect(!b.allowsGaplessPrebuffer)
    }

    @Test("Liquid Glass is standard chrome but yields on constrained devices")
    func glassOverrideRespectsDevice() {
        #expect(!budget().prefersCheapChrome)
        #expect(!budget(glassOverride: true).prefersCheapChrome)
        #expect(!budget(lowPower: true, glassOverride: true).prefersCheapChrome)
        #expect(budget(thermal: .serious, glassOverride: true).prefersCheapChrome)
        #expect(budget(active: false, glassOverride: true).prefersCheapChrome)
    }

    @Test("Thermal buckets map from ProcessInfo and split at serious")
    func thermalMapping() {
        #expect(ThermalPressure(ProcessInfo.ThermalState.nominal) == .nominal)
        #expect(ThermalPressure(ProcessInfo.ThermalState.fair) == .fair)
        #expect(ThermalPressure(ProcessInfo.ThermalState.serious) == .serious)
        #expect(ThermalPressure(ProcessInfo.ThermalState.critical) == .critical)
        #expect(ThermalPressure.fair < .serious)
        #expect(!ThermalPressure.fair.requiresBackOff)
        #expect(ThermalPressure.serious.requiresBackOff)
        #expect(ThermalPressure.critical.requiresBackOff)
    }
}

/// Recovery is deliberately slower than degradation: a device sitting on a thermal boundary must
/// not flip the UI between "animated" and "flat" every few seconds.
@Suite("ThermalHysteresis")
struct ThermalHysteresisTests {
    @Test("Escalation applies immediately")
    func escalatesImmediately() {
        var latch = ThermalHysteresis(restoreDelay: 20)
        let hot = latch.update(observed: .serious, now: 0)
        #expect(hot.pressure == .serious)
        #expect(!hot.needsRestoreRecheck)
        // Even a cooler reading one second later cannot restore the expensive policy yet.
        let cooling = latch.update(observed: .nominal, now: 1)
        #expect(cooling.pressure == .serious)
        #expect(cooling.needsRestoreRecheck)
    }

    @Test("Restore waits out the cool-down window")
    func restoresAfterDelay() {
        var latch = ThermalHysteresis(restoreDelay: 20)
        _ = latch.update(observed: .critical, now: 0)
        // The cool-down window starts at the first cooler reading (t = 5), not at the heat peak.
        #expect(latch.update(observed: .nominal, now: 5).pressure == .critical)
        #expect(latch.update(observed: .nominal, now: 24.9).pressure == .critical)
        let restored = latch.update(observed: .nominal, now: 25)
        #expect(restored.pressure == .nominal)
        #expect(!restored.needsRestoreRecheck)
    }

    @Test("Re-heating restarts the cool-down window")
    func reheatRestartsWindow() {
        var latch = ThermalHysteresis(restoreDelay: 20)
        _ = latch.update(observed: .serious, now: 0)
        _ = latch.update(observed: .nominal, now: 10)   // cool-down starts
        _ = latch.update(observed: .serious, now: 12)   // hot again
        #expect(latch.update(observed: .nominal, now: 30).pressure == .serious)
        #expect(latch.update(observed: .nominal, now: 50).pressure == .nominal)
    }

    @Test("A steady temperature clears the pending restore")
    func steadyClearsRestore() {
        var latch = ThermalHysteresis(restoreDelay: 20)
        _ = latch.update(observed: .serious, now: 0)
        #expect(latch.update(observed: .nominal, now: 1).needsRestoreRecheck)
        let steady = latch.update(observed: .serious, now: 2)
        #expect(steady.pressure == .serious)
        #expect(!steady.needsRestoreRecheck)
    }
}

/// The governor is the one place that reads real system state; these tests only exercise the
/// transitions it owns (foreground/background, memory pressure) so they stay deterministic.
@Suite("PerformanceGovernor", .serialized)
@MainActor
struct PerformanceGovernorTests {
    @Test("Foreground/background transitions shrink and restore the budget")
    func appActiveTransitions() {
        let governor = PerformanceGovernor(restoreDelay: 5)
        // `refresh()` publishes into the app-wide façade; other suites read it, so hand the
        // unconstrained placeholder back when this test finishes.
        defer { LumaPerformance.publish(.placeholder) }
        // Whatever the machine reports (thermal, Low Power, Reduce Motion), backgrounding must
        // remove the optional work and coming back must restore the *previous* policy — comparing
        // against the pre-background budget keeps this deterministic on a loaded CI box.
        let before = governor.budget
        governor.setAppActive(false)
        #expect(!governor.budget.isAppActive)
        #expect(!governor.budget.allowsDecorativeMotion)
        #expect(!governor.budget.allowsArtworkPrefetch)
        // The non-isolated façade must move in lockstep: that is what views and the audio render
        // thread actually read.
        #expect(LumaPerformance.budget == governor.budget)

        governor.setAppActive(true)
        #expect(governor.budget.isAppActive)
        #expect(governor.budget == before)
        governor.stop()
    }

    @Test("A memory warning defers heavy artwork work")
    func memoryPressureDefersHeavyWork() {
        let governor = PerformanceGovernor(restoreDelay: 5)
        defer { LumaPerformance.publish(.placeholder) }
        governor.handleMemoryPressure()
        #expect(governor.isMemoryPressured)
        #expect(!governor.budget.allowsHeavyColorAnalysis)
        #expect(!governor.budget.allowsBeatVisuals)
        governor.stop()
    }

    @Test("A preparation pass pauses decoration and restores it afterwards")
    func libraryPreparationBudgetTransition() {
        let governor = PerformanceGovernor(restoreDelay: 5)
        defer { LumaPerformance.publish(.placeholder) }
        let before = governor.budget
        governor.setLibraryPreparing(true)
        #expect(governor.isLibraryPreparing)
        #expect(!governor.budget.allowsDecorativeMotion)
        #expect(!governor.budget.allowsArtworkPrefetch)
        #expect(governor.budget.allowsLyricScrollMotion)
        governor.setLibraryPreparing(false)
        #expect(!governor.isLibraryPreparing)
        #expect(governor.budget == before)
        governor.stop()
    }
}
