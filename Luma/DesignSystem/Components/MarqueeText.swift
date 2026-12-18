// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Allows a parent title-swipe container to freeze the marquee while the user
/// is dragging. The marquee owns its own offset; the gesture only controls this
/// flag, so the two horizontal motions never share state.
private struct MarqueePausedKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var marqueePaused: Bool {
        get { self[MarqueePausedKey.self] }
        set { self[MarqueePausedKey.self] = newValue }
    }
}

/// Timing of the title marquee, kept apart from the view so it can be tested.
///
/// Music's own `MarqueeView` (iOS 26.1+, the old `MPUMarqueeView`) scrolls one way
/// at a constant rate, with a copy of the text following after a gap, and pauses
/// before every lap. Its defaults are not public; these values are the ones a
/// Control Center reimplementation of `MPUMarqueeView` uses (30 pt/s, a 3 s pause,
/// a 32 pt gap) and should be checked against a screen recording of Music.
nonisolated struct MarqueeTiming: Equatable, Sendable {
    /// Pause before the first lap and between laps, in seconds.
    var delay: Double = 3.0
    /// Scrolling speed, in points per second, the same for every title length.
    var rate: Double = 30
    /// Space between the text and the copy that follows it.
    var gap: CGFloat = 32
    /// Width of the edge fade: 16 pt in Now Playing, 12 pt in the mini player.
    var fade: CGFloat = 16
    /// A title has to overflow by more than this to scroll.
    var threshold: CGFloat = 4
    /// Time for the leading fade to come in or go out.
    var fadeTransition: Double = 0.2

    static let nowPlaying = MarqueeTiming()
    static let miniPlayer = MarqueeTiming(fade: 12)

    func shouldScroll(textWidth: CGFloat, containerWidth: CGFloat) -> Bool {
        containerWidth > 0 && textWidth - containerWidth > threshold
    }

    /// One lap moves the copy exactly onto the original's place.
    func travel(textWidth: CGFloat) -> CGFloat { textWidth + gap }

    func scrollDuration(textWidth: CGFloat) -> Double {
        guard rate > 0 else { return 0 }
        return Double(travel(textWidth: textWidth)) / rate
    }

    /// With coordinated lines, a lap lasts as long as the longest line's scroll.
    func iterationDuration(textWidth: CGFloat, groupMax: Double?) -> Double {
        max(scrollDuration(textWidth: textWidth), groupMax ?? 0)
    }
}

/// Single-line title that scrolls when it overflows its container, the way Music does:
/// one direction, a copy following after a gap, a pause before each lap. Short titles
/// stay static and leading-aligned. When title motion is off (Reduce Motion, serious heat,
/// background; see `allowsTitleMarquee`) an overflowing title is truncated with "…".
///
/// Important: measurement uses an overlay/`fixedSize` that must NOT participate in layout —
/// otherwise a long title expands the parent (full player HStack) past the screen width and
/// clips title, scrubber, and controls on both edges.
struct MarqueeText: View {
    let text: String
    var font: Font = .body
    var color: Color = .primary
    var timing: MarqueeTiming = .nowPlaying

    @State private var textWidth: CGFloat = 0
    @State private var containerWidth: CGFloat = 0
    @State private var offset: CGFloat = 0
    /// The leading fade shows only while the text moves; at rest the start is sharp.
    @State private var isMoving = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.marqueePaused) private var isPaused
    @Environment(\.layoutDirection) private var layoutDirection
    /// Observed so the scroll loop starts/stops with the performance budget (Reduce Motion, Low
    /// Power Mode, thermal pressure, background) — a marquee is pure decoration and can be the
    /// only animation running in a long list.
    @State private var governor = PerformanceGovernor.shared

    private var overflows: Bool {
        timing.shouldScroll(textWidth: textWidth, containerWidth: containerWidth)
    }

    private var scrolls: Bool { overflows && governor.budget.allowsTitleMarquee }

    var body: some View {
        // Invisible single-line glyph sets the correct height for `font` without widening layout.
        Text("\u{00A0}")
            .font(font)
            .opacity(0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .leading) {
                if scrolls {
                    HStack(spacing: timing.gap) {
                        line
                        // The copy that follows; VoiceOver reads the title once.
                        line.accessibilityHidden(true)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .offset(x: offset)
                } else if overflows {
                    // Motion is off: say the title is cut, as a plain label does.
                    Text(text)
                        .font(font)
                        .foregroundStyle(color)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    line.fixedSize(horizontal: true, vertical: false)
                }
            }
            .background(alignment: .leading) {
                // Measures the text's natural width without taking part in layout.
                Text(text)
                    .font(font)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .hidden()
                    .background(
                        GeometryReader { geo in
                            Color.clear.preference(key: MarqueeTextWidthKey.self, value: geo.size.width)
                        }
                    )
            }
            .clipped()
            // Mask the container, not the moving text: the fade stays anchored to the
            // visible edges while the title scrolls underneath.
            .mask { edgeMask }
            .background(
                GeometryReader { geo in
                    Color.clear.preference(key: MarqueeContainerWidthKey.self, value: geo.size.width)
                }
            )
            // Debounce preference → @State: during player side-panel width animations, raw
            // preference churn can invalidate the tree every frame and freeze the UI (iPad).
            .onPreferenceChange(MarqueeTextWidthKey.self) { newValue in
                if abs(newValue - textWidth) > 2 { textWidth = newValue }
            }
            .onPreferenceChange(MarqueeContainerWidthKey.self) { newValue in
                if abs(newValue - containerWidth) > 2 { containerWidth = newValue }
            }
            .task(id: marqueeTaskID) {
                // Any change (new track, size, pause, motion policy) starts again from rest.
                resetOffset()
                guard scrolls, scenePhase == .active, !isPaused else { return }
                await runLaps()
            }
            .onDisappear { resetOffset() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
    }

    private var line: some View {
        Text(text)
            .font(font)
            .foregroundStyle(color)
            .lineLimit(1)
    }

    /// One linear animation per lap; nothing is drawn while the marquee waits.
    private func runLaps() async {
        // Right-to-left titles flow towards the trailing (left) edge as well.
        let direction: CGFloat = layoutDirection == .rightToLeft ? 1 : -1
        let distance = timing.travel(textWidth: textWidth)
        let duration = timing.scrollDuration(textWidth: textWidth)
        guard duration > 0 else { return }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(timing.delay))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: timing.fadeTransition)) { isMoving = true }
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                withAnimation(.linear(duration: duration), completionCriteria: .logicallyComplete) {
                    offset = direction * distance
                } completion: {
                    done.resume()
                }
            }
            guard !Task.isCancelled else { return }
            // The copy now sits exactly where the text started: snapping back is invisible.
            resetOffset()
            withAnimation(.easeInOut(duration: timing.fadeTransition)) { isMoving = false }
        }
    }

    private func resetOffset() {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            offset = 0
            isMoving = false
        }
    }

    /// Fixed-width fades: the trailing edge whenever the title overflows, the leading
    /// edge only while it moves (`.leading`/`.trailing` follow the layout direction).
    @ViewBuilder
    private var edgeMask: some View {
        if scrolls {
            HStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                    .frame(width: isMoving ? timing.fade : 0)
                Rectangle()
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: timing.fade)
            }
        } else {
            Color.white
        }
    }

    /// Restart only when the title, measured layout, motion policy, foreground
    /// state or pause state changes — not on every width tick.
    private var marqueeTaskID: String {
        "\(text)|\(Int(textWidth.rounded()))|\(Int(containerWidth.rounded()))|\(governor.budget.allowsTitleMarquee)|\(scenePhase == .active)|\(isPaused)"
    }
}

private struct MarqueeTextWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    /// `max`, not "last wins": the measuring text sits in a background, and the overlay
    /// that follows it reports the default 0, which would otherwise erase the width and
    /// leave every long title clipped and still.
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct MarqueeContainerWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    /// `max` for the same reason as `MarqueeTextWidthKey`: a sibling's default 0 must not
    /// erase the measured container, or nothing ever counts as overflowing.
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
