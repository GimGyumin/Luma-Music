// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import Combine
import AVFoundation
import MediaPlayer

/// Custom volume slider matching Apple Music Now Playing:
/// thin pill at rest, thick white pill while pressed/dragging — no circular thumb.
/// Displays `AVAudioSession.outputVolume` (KVO). Writes system volume via hidden `MPVolumeView`
/// only for user-posted `userTarget` values (no KVO feedback loop).
struct SystemVolumeView: View {
    var contentColor: Color = .white
    /// Artwork-derived tint for the unfilled track; nil keeps the white-alpha
    /// track used by the standard/wide players.
    var trackTint: Color? = nil
    /// Phone portrait: fully resolved album-aware track/fill colours.
    var trackColor: Color? = nil
    var fillColor: Color? = nil
    var pressedFillColor: Color? = nil
    var sliderHeight: CGFloat = 36
    var sliderTrackHeight: CGFloat = 6
    var sliderActiveTrackHeight: CGFloat = 14
    var flatFillEnd = false

    @State private var volumeMirror = OutputVolumeMirror()

    /// Slider value in 0...1, backed by the mirrored output volume.
    private var levelBinding: Binding<TimeInterval> {
        Binding(
            get: { TimeInterval(volumeMirror.displayVolume) },
            set: { requestedLevel in
                let clampedLevel = Float(max(0, min(1, requestedLevel)))
                #if targetEnvironment(simulator)
                volumeMirror.displayVolume = clampedLevel
                #else
                volumeMirror.setUserVolume(clampedLevel)
                #endif
            }
        )
    }

    /// Explicit track colour first, then the artwork tint, then translucent content colour.
    private var restingTrackColor: Color {
        if let trackColor { return trackColor }
        if let trackTint { return trackTint.opacity(0.45) }
        return contentColor.opacity(0.22)
    }

    private var volumePercent: Int {
        Int(volumeMirror.displayVolume * 100)
    }

    var body: some View {
        ProgressSlider(
            value: levelBinding,
            total: 1.0,
            onEditingChanged: { isDragging in volumeMirror.setEditing(isDragging) },
            trackColor: restingTrackColor,
            fillColor: fillColor ?? contentColor,
            pressedFillColor: pressedFillColor,
            height: sliderHeight,
            trackHeight: sliderTrackHeight,
            // Match Music's restrained active state: a modest thicker white fill,
            // not the previous 28pt grey capsule that dominated the player footer.
            activeTrackHeight: sliderActiveTrackHeight,
            dragMinimumDistance: 0,
            flatFillEnd: flatFillEnd,
            // A tap only shows the active bar — it must not slam the volume to that position.
            ignoresTapForValueChange: true
        )
        .background {
            #if !targetEnvironment(simulator)
            // Keep one MPVolumeView attached for the lifetime of this control. Re-creating a
            // zero-sized view for every drag sample occasionally left its internal UISlider
            // unavailable, so the visual slider moved while the system volume did not.
            //
            // Mounted lazily: MPVolumeView talks to MediaRemote, which is denied to third-party
            // apps (`getSystemIsMuted` → ClientNotEntitled). There is no reason to pay that (or
            // log it) at launch when the volume slider is never touched.
            if volumeMirror.needsVolumeWriter {
                SystemVolumeBridge(mirror: volumeMirror)
                    .frame(width: 1, height: 1)
                    .opacity(0.001)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            #endif
        }
        .accessibilityLabel(Text("Volume"))
        .accessibilityValue("\(volumePercent)%")
        .task {
            // Read the live volume once the view appears: an early read made before the audio
            // session was configured can be stale. This only updates the display.
            volumeMirror.resyncWithSession()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { _ in
            // Each output route (AirPlay, AirPods, speaker) keeps its own level, so show the
            // level of the route now in use. Nothing is written to the system here.
            volumeMirror.resyncWithSession()
        }
    }
}

// MARK: - Volume observer

/// Keeps `displayVolume` in step with `AVAudioSession.outputVolume`, so hardware buttons and
/// Control Center move the slider. Only `setUserVolume(_:)`, called from the slider, queues a
/// value for the system; the KVO callback and the initial read just update the display.
@Observable
@MainActor
private final class OutputVolumeMirror {
    /// Slider position: set at once from the user's drag, and animated from KVO otherwise.
    var displayVolume: Float = 0
    /// True once the user has touched the control. Gates the hidden `MPVolumeView`, so the
    /// MediaRemote round-trip it performs only happens for someone who actually changes volume.
    private(set) var needsVolumeWriter = false
    /// True while the user is dragging — keeps the KVO from yanking the slider position out from under the finger.
    private var isEditing = false
    /// Retained until MPVolumeView has created its private UISlider.
    private var pendingUserTarget: Float?
    private weak var volumeView: MPVolumeView?
    private var volumeObservation: NSKeyValueObservation?

    init() {
        let session = AVAudioSession.sharedInstance()
        displayVolume = session.outputVolume
        volumeObservation = session.observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            guard let observedLevel = change.newValue else { return }
            Task { @MainActor [weak self] in
                self?.showObservedLevel(observedLevel)
            }
        }
    }

    /// Animates the display to a level reported by KVO, unless a drag currently owns the value.
    private func showObservedLevel(_ level: Float) {
        if isEditing { return }
        // The spring only affects what is drawn; nothing here is sent to the system.
        withAnimation(.spring(response: 0.2, dampingFraction: 0.8)) {
            displayVolume = level
        }
    }

    /// Reads the current system level into the display. Corrects a stale value read before the
    /// audio session was set up. Never queues a write.
    func resyncWithSession() {
        displayVolume = AVAudioSession.sharedInstance().outputVolume
    }

    func setEditing(_ editing: Bool) {
        if editing {
            // A press on the slider is enough to need the writer: the value may follow immediately.
            needsVolumeWriter = true
        }
        isEditing = editing
        guard !editing else { return }
        // A KVO update may have been skipped during the drag. Re-read shortly after the last
        // MPVolumeView event so the slider settles on the level iOS actually applied.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            if let mirror = self, !mirror.isEditing {
                mirror.resyncWithSession()
            }
        }
    }

    func setUserVolume(_ volume: Float) {
        needsVolumeWriter = true
        displayVolume = volume
        pendingUserTarget = volume
        applyPendingUserVolume()
    }

    func attach(_ view: MPVolumeView) {
        volumeView = view
        // MPVolumeView may create its slider after the first layout pass.
        applyPendingUserVolume()
        Task { @MainActor [weak self, weak view] in
            await Task.yield()
            guard let self, let view else { return }
            self.volumeView = view
            self.applyPendingUserVolume()
        }
    }

    private func applyPendingUserVolume() {
        guard let target = pendingUserTarget,
              let slider = volumeView?.subviews.compactMap({ $0 as? UISlider }).first else { return }
        pendingUserTarget = nil
        slider.setValue(target, animated: false)
        // On newer iOS releases assigning UISlider.value alone is not guaranteed to invoke
        // MPVolumeView's volume route. Deliver the same control event as a native drag.
        slider.sendActions(for: .valueChanged)
    }

    // NSKeyValueObservation auto-invalidates on dealloc — no deinit needed.
}

// MARK: - Hidden MPVolumeView for writing system volume

/// Hosts the invisible `MPVolumeView` whose internal `UISlider` is the only way to change the
/// system volume. It hands the view to the mirror, which forwards only values the user dragged
/// to, without animation; observed changes never reach it.
private struct SystemVolumeBridge: UIViewRepresentable {
    let mirror: OutputVolumeMirror

    func makeUIView(context: Context) -> MPVolumeView {
        let hostedView = MPVolumeView(frame: CGRect(origin: .zero, size: CGSize(width: 1, height: 1)))
        hostedView.isUserInteractionEnabled = false
        mirror.attach(hostedView)
        return hostedView
    }

    func updateUIView(_ volumeView: MPVolumeView, context: Context) {
        mirror.attach(volumeView)
    }
}
