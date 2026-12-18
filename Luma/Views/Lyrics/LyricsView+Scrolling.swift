// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import Translation
import SwiftSonic
import OSLog
import QuartzCore

extension LyricsView {
    var scrollRequest: LyricFollowRequest? {
        guard presentationIsVisible != false, viewModel.followsPlayback,
              viewModel.followState.allowsAutomaticScroll,
              viewModel.autoScrollEnabled || viewModel.pendingSeekScrollIndex != nil else { return nil }
        let target: LyricFollowRequest.Target
        if viewModel.hasInstrumentalGap {
            target = .gap(after: viewModel.instrumentalGapAfterIndex)
        } else {
            target = .line(scrollFocusIndex)
        }
        return LyricFollowRequest(target: target, restoreToken: viewModel.scrollRestoreToken,
            seekRevision: viewModel.timelineJumpRevision)
    }

    func restorePresentation(proxy: ScrollViewProxy) {
        if let request = scrollRequest {
            follow(request, proxy: proxy)
        } else if !viewModel.followsPlayback, let index = viewModel.unsyncedScrollIndex,
                  viewModel.displayRows.indices.contains(index) {
            proxy.scrollTo(index, anchor: .top)
        }
    }

    func follow(_ request: LyricFollowRequest, proxy: ScrollViewProxy, correctingLayout: Bool = false) {
        let priorRequest = lastFollowRequest
        guard correctingLayout || priorRequest != request else { return }
        let returningFromGap: Bool
        if case .gap? = priorRequest?.target { returningFromGap = true }
        else { returningFromGap = false }
        lastFollowRequest = request
        lastScrollLayout = scrollLayout
        let tapped = viewModel.pendingSeekScrollIndex
        if tapped != nil { viewModel.pendingSeekScrollIndex = nil }
        switch tapped.map({ LyricFollowRequest.Target.line($0) }) ?? request.target {
        case .gap:
            if correctingLayout {
                proxy.scrollTo("instrumental-gap", anchor: currentLineScrollAnchor)
                return
            }
            scrollMotion.stop()
            lastAutoScrolledIndex = nil
            lineCascade = LyricLineCascade()
            withAnimation(reduceMotion ? nil : LumaAnimation.lyricScroll) {
                proxy.scrollTo("instrumental-gap", anchor: currentLineScrollAnchor)
            }
        case .line(nil):
            return
        case .line(let index?):
            let previous = lastAutoScrolledIndex
            lastAutoScrolledIndex = index
            let restoring = priorRequest?.restoreToken != request.restoreToken
            let changedSeek = (priorRequest?.seekRevision ?? 0) != request.seekRevision
            let seeking = tapped != nil || (returningFromGap && priorRequest != request) || changedSeek
                || (viewModel.followState == .reacquiringFollow && restoring)
                || viewModel.playerState.pendingSeekPosition != nil
            scroll(to: index, from: previous, proxy: proxy, seeking: seeking, correctingLayout: correctingLayout)
        }
    }

    func scroll(to index: Int, from previous: Int?, proxy: ScrollViewProxy, seeking: Bool, correctingLayout: Bool) {
        // A layer toggle changes the measured height once. Re-anchor after it settles
        // without launching a second scroll/cascade animation on top of playback.
        if correctingLayout {
            scrollMotion.stop()
            proxy.scrollTo(index, anchor: scrollAnchor(for: index))
            return
        }
        let rows = viewModel.displayRows
        let currentStart = rows.indices.contains(index) ? rows[index].startMs : nil
        let previousStart = previous.flatMap { rows.indices.contains($0) ? rows[$0].startMs : nil }
        let playbackTime = viewModel.karaokePlaybackMs
        let clock = max(playbackTime, currentStart ?? playbackTime)
        let nextStart = viewModel.playbackTimeline.nextStart(after: clock, leadOnly: true)
            ?? viewModel.playbackTimeline.nextStart(after: clock)
        let cadence = LyricScrollCadence(previousStart: previousStart, currentStart: currentStart,
            nextStart: nextStart, playbackTime: playbackTime)
        let anchor = scrollAnchor(for: index)
        let travel = LyricLineCascade.measuredTravel(previous: previous, target: index,
            heights: rowHeights, spacing: lineStackSpacing, viewportHeight: viewportHeight)
        if !seeking, allowsAdaptiveScroll, let previous,
           let response = scrollMotion.move(to: index, anchor: anchor.y, viewport: viewportHeight,
               cadence: cadence, lowPower: governor.budget.isLowPowerMode,
                forwardOnly: index >= previous) {
            updateLineCascade(to: index, travel: travel, spring: adaptiveSpring(response))
            return
        }

        // An unseen row, a seek or an accessibility restore belongs to the native reader.
        scrollMotion.stop()
        let style = LyricScrollTiming.style(previous: previous, target: index,
            seeking: seeking, reduceMotion: reduceMotion)
        let animation: Animation?
        switch style {
        case .stationary:
            lineCascade = LyricLineCascade()
            animation = nil
        case .glide:
            lineCascade = LyricLineCascade()
            animation = .smooth(duration: 0.46)
        case .spring:
            let distance = previous.flatMap { rowHeights[$0].map { $0 + lineStackSpacing } } ?? primaryFontSize * 2
            let response = LyricScrollTrajectory.response(from: .init(offset: 0, velocity: 0),
                to: Double(distance), cadence: cadence)
            let spring = adaptiveSpring(response)
            updateLineCascade(to: index, travel: travel, spring: spring)
            animation = .interpolatingSpring(spring)
        }
        withAnimation(animation) { proxy.scrollTo(index, anchor: anchor) }
    }

    func adaptiveSpring(_ response: Double) -> Spring {
        Spring(mass: 1, stiffness: response * response, damping: 2 * response, allowOverDamping: true)
    }

    func updateLineCascade(to index: Int, travel: CGFloat?, spring: Spring) {
        if allowsLineCascade, density == .compact, !viewModel.usesSpeakerLayout, let travel {
            lineCascade.retarget(to: index, travel: travel, spring: spring, now: CACurrentMediaTime())
        } else {
            lineCascade = LyricLineCascade()
        }
    }
}
