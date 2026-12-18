// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.
//
// SwiftUI host for the Luma Flow background (independent implementation).
// One instance sits behind Now Playing, lyrics and queue, so all three share
// the same artwork texture, palette, motion phase and bass response.

import SwiftUI
import MetalKit

/// Pure power/visibility policy, unit-tested in LumaFlowPolicyTests.
nonisolated enum LumaFlowPolicy {
    /// Slow ambient motion: needs a visible surface, the user setting, no Reduce
    /// Motion, and a budget that allows decorative motion (not hot, not Low Power).
    static func motionEnabled(visible: Bool, animatedSetting: Bool, reduceMotion: Bool,
                              budget: PerformanceBudget) -> Bool {
        visible && animatedSetting && !reduceMotion && budget.allowsArtworkMotion
    }

    /// Bass response: also needs playback and the bass setting. Never in Low
    /// Power Mode (an explicit power request) and never without PCM.
    static func pulseEnabled(visible: Bool, animatedSetting: Bool, bassSetting: Bool,
                             isPlaying: Bool, reduceMotion: Bool, budget: PerformanceBudget) -> Bool {
        visible && animatedSetting && bassSetting && isPlaying && !reduceMotion
            && !budget.isLowPowerMode && budget.allowsBeatVisuals
    }

    /// The motion is slow (the described web player caps itself at 15 fps), so 20
    /// is plenty; kicks use 30. Higher rates competed with lyric scrolling and
    /// the artwork crossfade for the same frames.
    static func framesPerSecond(pulse: Bool, budget: PerformanceBudget) -> Int {
        if budget.isLowPowerMode || budget.thermalPressure >= .fair { return 15 }
        return pulse ? 30 : 20
    }

    /// The short album crossfade needs the display rate: a fade drawn at the slow
    /// motion rate shows visible steps.
    static func crossfadeFramesPerSecond(base: Int) -> Int {
        base <= 15 ? 30 : 60
    }
}

/// Where the flow is actually shown.
///
/// The renderer must be stopped, not merely faded, on pages that paint over it.
/// Keeping the MTKView presented behind an opacity-0 layer left a hidden 30/60 fps
/// GPU pass running on the queue and immersive pages.
nonisolated enum LumaFlowVisibility {
    /// The artwork field is the one backdrop for Now Playing, lyrics and the
    /// queue. Only an immersive sleeve covers it, on the player page.
    static func showsFlow(surface: PlayerSurface, immersiveSleeve: Bool) -> Bool {
        surface != .player || !immersiveSleeve
    }

    /// Whether the Metal renderer should run. A waiting cover keeps it off
    /// until there is artwork to sample.
    static func isPresented(surface: PlayerSurface, waitsForCover: Bool, immersiveSleeve: Bool) -> Bool {
        !waitsForCover && showsFlow(surface: surface, immersiveSleeve: immersiveSleeve)
    }
}

struct LumaFlowBackground: View {
    let coverImage: PlatformImage?
    let fallbackColor: Color
    let isPlaying: Bool
    var animated = true
    var isPresented = true

    @AppStorage(LumaFlowSettings.bassResponseKey) private var bassResponse = true
    @Environment(\.playbackVisualsPresented) private var surfacePresented
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var governor = PerformanceGovernor.shared
    @State private var isOnScreen = false
    @State private var metalUnavailable = false

    private var visible: Bool { isOnScreen && isPresented && surfacePresented && scenePhase == .active }

    private var settings: LumaFlowRenderer.Settings {
        let budget = governor.budget
        let motion = LumaFlowPolicy.motionEnabled(visible: visible, animatedSetting: animated,
                                                  reduceMotion: reduceMotion, budget: budget)
        let pulse = LumaFlowPolicy.pulseEnabled(visible: visible, animatedSetting: animated,
                                                bassSetting: bassResponse, isPlaying: isPlaying,
                                                reduceMotion: reduceMotion, budget: budget)
        return .init(renderEnabled: visible && coverImage != nil, motionEnabled: motion,
                     pulseEnabled: pulse,
                     framesPerSecond: LumaFlowPolicy.framesPerSecond(pulse: pulse, budget: budget))
    }

    var body: some View {
        ZStack {
            fallbackColor
            if !metalUnavailable {
                LumaFlowSurface(image: coverImage, settings: settings) { metalUnavailable = true }
                    .opacity(coverImage == nil ? 0 : 1)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { isOnScreen = true }
        .onDisappear { isOnScreen = false }
        .onChange(of: governor.budget.isMemoryPressured) { _, pressured in
            if pressured { LumaFlowResources.shared.purge() }
        }
    }
}

enum LumaFlowSettings {
    static let bassResponseKey = "luma.visuals.bassResponse"
}

private struct LumaFlowSurface: UIViewRepresentable {
    let image: PlatformImage?
    let settings: LumaFlowRenderer.Settings
    let onUnavailable: () -> Void

    func makeCoordinator() -> LumaFlowRenderer { LumaFlowRenderer() }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: LumaFlowResources.shared.device)
        view.colorPixelFormat = .bgra8Unorm
        context.coordinator.onUnavailable = onUnavailable
        context.coordinator.attach(view)
        context.coordinator.update(image: image, settings: settings)
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        context.coordinator.update(image: image, settings: settings)
    }

    static func dismantleUIView(_ view: MTKView, coordinator: LumaFlowRenderer) {
        coordinator.detach()
    }
}
