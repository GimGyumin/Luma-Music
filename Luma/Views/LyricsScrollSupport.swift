// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import Translation
import SwiftSonic
import OSLog
import QuartzCore

enum LyricsChromeScrollAction: Equatable {
    case hide
    case reveal
}

/// Keeps scroll samples outside SwiftUI observation and allows one transition per drag.
@MainActor
final class LyricsChromeScrollTracker {
    private var isDragging = false
    private var didChangeChrome = false
    private var lastSampleTime: CFTimeInterval?
    private var travel: CGFloat = 0

    func beginDrag() {
        isDragging = true
        didChangeChrome = false
        lastSampleTime = nil
        travel = 0
    }

    func endDrag() {
        isDragging = false
    }

    func observe(delta: CGFloat, now: CFTimeInterval, isHidden: Bool) -> LyricsChromeScrollAction? {
        guard isDragging, !didChangeChrome, delta.isFinite, now.isFinite else { return nil }
        let previousTime = lastSampleTime
        lastSampleTime = now
        guard let previousTime, now > previousTime, now - previousTime <= 0.16 else {
            travel = 0
            return nil
        }
        let directedDelta = isHidden ? -delta : delta
        let speed = directedDelta / max(now - previousTime, 1.0 / 120)
        let minimumSpeed: CGFloat = isHidden ? 350 : 460
        guard speed >= minimumSpeed else {
            travel = 0
            return nil
        }
        travel += directedDelta
        guard travel >= 14 else { return nil }
        didChangeChrome = true
        return isHidden ? .reveal : .hide
    }
}

struct LyricFollowRequest: Equatable {
    enum Target: Equatable {
        case line(Int?)
        case gap(after: Int?)
    }
    let target: Target
    let restoreToken: Int
    let seekRevision: Int
}

struct LyricLayoutConfiguration: Equatable {
    let viewportHeight: CGFloat
    let bottomInset: CGFloat
    let rowHeight: CGFloat?
    let translations: Bool
    let pronunciations: Bool
    let primary: String
}

nonisolated enum LyricScrollTiming {
    enum Style { case stationary, glide, spring }

    static func style(previous: Int?, target: Int, seeking: Bool, reduceMotion: Bool) -> Style {
        if reduceMotion { return .stationary }
        if seeking { return .glide }
        guard let previous else { return .stationary }
        return abs(target - previous) <= 3 ? .spring : .glide
    }
}

/// ScrollView aligns the same fraction of the row and the unobscured viewport.
/// Account for the measured block height, including translations and wrapping.
nonisolated enum LyricScrollGeometry {
    /// ScrollView clamps offsets at its content end. Reserve enough space after
    /// the last row for exactly the same anchor used by every earlier verse.
    static func trailingSpace(viewportHeight: CGFloat, bottomInset: CGFloat, rowHeight: CGFloat, anchor: CGFloat) -> CGFloat {
        max(0, (viewportHeight - rowHeight) * (1 - min(1, max(0, anchor))) - bottomInset)
    }

    static func anchor(viewportHeight: CGFloat, bottomInset: CGFloat, rowHeight: CGFloat, preferredTop: CGFloat = 64) -> CGFloat {
        let available = max(0, viewportHeight - bottomInset)
        let travel = max(0, viewportHeight - rowHeight)
        guard travel > 0, rowHeight < available else { return 0 }
        // ScrollView anchors use its full viewport, including content margins.
        // Leave the reserved bottom region clear even when the row nearly fills it.
        let top = min(preferredTop, available * 0.22, available - rowHeight)
        return max(0, min(1, top / travel))
    }
}
