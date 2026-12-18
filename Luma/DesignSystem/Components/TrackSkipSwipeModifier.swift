// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import UIKit

extension View {
    /// Lets a horizontal swipe on the player artwork change the track: left for next, right for previous.
    func trackSkipSwipe(playerState: PlayerState) -> some View {
        modifier(TrackSkipSwipe(playerState: playerState))
    }
}

/// Decisions of the artwork swipe, kept apart from the gesture so they can be tested.
nonisolated enum PlayerArtworkGesturePolicy {
    enum Skip: Equatable, Sendable {
        case next, previous
    }

    private static let distanceThreshold: CGFloat = 80
    private static let velocityThreshold: CGFloat = 200

    /// A pan counts as horizontal only when it clearly is; the rest belongs to the zoom dismissal.
    static func isHorizontal(velocity: CGSize) -> Bool {
        abs(velocity.width) > abs(velocity.height) * 1.2
    }

    /// The skip a finished pan asks for, or nil when it was too short and too slow.
    static func skip(translation: CGFloat, velocity: CGFloat) -> Skip? {
        if translation < -distanceThreshold || velocity < -velocityThreshold { return .next }
        if translation > distanceThreshold || velocity > velocityThreshold { return .previous }
        return nil
    }
}

private struct TrackSkipSwipe: ViewModifier {
    let playerState: PlayerState

    @Environment(\.appContainer) private var container
    @State private var offset: CGFloat = 0
    @State private var isSkipping = false

    /// How far the outgoing cover travels before the new one enters from the other side.
    private static let exitDistance: CGFloat = 300

    func body(content: Content) -> some View {
        content
            .offset(x: offset)
            .opacity(1 - min(abs(offset) / 200, 0.4))
            .gesture(PlayerHorizontalPanGesture(onEvent: handle))
            .onChange(of: playerState.currentTrack?.id) { offset = 0 }
    }

    private func handle(_ event: PlayerHorizontalPanGesture.Event) {
        guard !isSkipping, !playerState.isLiveStream else { return }
        switch event {
        case .moved(let translation):
            offset = translation
        case .ended(let translation, let velocity):
            if let skip = PlayerArtworkGesturePolicy.skip(translation: translation, velocity: velocity) {
                perform(skip)
            } else {
                settle()
            }
        case .cancelled:
            settle()
        }
    }

    private func perform(_ skip: PlayerArtworkGesturePolicy.Skip) {
        let exit = skip == .next ? -Self.exitDistance : Self.exitDistance
        isSkipping = true
        HapticFeedback.medium.trigger()
        withAnimation(.easeIn(duration: 0.18)) { offset = exit }
        Task {
            let player = container?.playerService
            switch skip {
            case .next: try? await player?.skipToNext()
            case .previous: try? await player?.skipToPrevious()
            }
            offset = -exit
            withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { offset = 0 }
            isSkipping = false
        }
    }

    private func settle() {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { offset = 0 }
    }
}

/// A pan that refuses to begin unless it is horizontal. The refusal has to happen before recognition:
/// once SwiftUI reports a change, UIKit's interactive zoom dismissal has already lost the touch.
struct PlayerHorizontalPanGesture: UIGestureRecognizerRepresentable {
    enum Event {
        case moved(CGFloat)
        case ended(translation: CGFloat, velocity: CGFloat)
        case cancelled
    }

    let onEvent: (Event) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> DirectionFilter { DirectionFilter() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        pan.maximumNumberOfTouches = 1
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let translation = pan.translation(in: pan.view).x
        switch pan.state {
        case .ended: onEvent(.ended(translation: translation, velocity: pan.velocity(in: pan.view).x))
        case .cancelled, .failed: onEvent(.cancelled)
        default: onEvent(.moved(translation))
        }
    }

    final class DirectionFilter: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let speed = pan.velocity(in: pan.view)
            return PlayerArtworkGesturePolicy.isHorizontal(velocity: CGSize(width: speed.x, height: speed.y))
        }
    }
}
