// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// A loading placeholder: a faint rounded rectangle that slowly breathes between 5% and 10% opacity
/// (no shimmer). The pulse only runs while the block is visible, the scene is active, it isn't covered,
/// and the performance budget allows decorative motion.
struct SkeletonBlock: View {
    let width: CGFloat?
    let height: CGFloat
    let cornerRadius: CGFloat

    @State private var isPulsing = false
    @State private var isVisible = false
    @State private var governor = PerformanceGovernor.shared
    @Environment(\.scenePhase) private var scenePhase
    /// False while the full player (or another full cover) hides this tab;
    /// a cover does not send `onDisappear` to the views underneath it.
    @Environment(\.playbackVisualsPresented) private var surfacePresented

    /// A slow, endlessly reversing fade.
    private static let breathing: Animation = .easeInOut(duration: 1.2).repeatForever(autoreverses: true)

    init(width: CGFloat? = nil, height: CGFloat, cornerRadius: CGFloat = 6) {
        self.width = width
        self.height = height
        self.cornerRadius = cornerRadius
    }

    private var shouldAnimate: Bool {
        guard isVisible, scenePhase == .active else { return false }
        return governor.budget.allowsDecorativeMotion && surfacePresented
    }

    private var fillOpacity: Double {
        isPulsing ? 0.10 : 0.05
    }

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Color.primary.opacity(fillOpacity))
            .frame(width: width, height: height)
            .onAppear { isVisible = true }
            .onDisappear {
                isVisible = false
                refreshPulse()
            }
            .onChange(of: shouldAnimate) { _, _ in
                refreshPulse()
            }
    }

    /// Starts the breathing fade when it should run, or stops it (without animation) when it shouldn't.
    private func refreshPulse() {
        let pulse = shouldAnimate
        withAnimation(pulse ? Self.breathing : nil) {
            isPulsing = pulse
        }
    }
}
