// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic
import Combine
import OSLog
import QuartzCore

extension LyricsViewModel {
    // MARK: Line Tracking

    /// Whether these lyrics have real per-line timestamps we can follow during playback.
    /// Servers sometimes mark plain text as `synced`, or stamp every line with `start: 0`.
    var followsPlayback: Bool {
        hasTimedPlayback
    }

    nonisolated static func hasUsableTiming(_ structured: StructuredLyrics) -> Bool {
        var firstStart: Int?
        for line in structured.line {
            guard let start = line.start else { continue }
            if let firstStart {
                if start != firstStart { return true }
            } else {
                firstStart = start
            }
        }
        return false
    }

    func update(elapsedMs: Int) {

        guard case .loaded(let structured) = state else {
            clearLineHighlight()
            clearInstrumentalGap()
            return
        }

        guard followsPlayback else {
            if currentLineIndex != nil || !activeLineIndices.isEmpty {
                clearLineHighlight()
            }
            clearInstrumentalGap()
            return
        }

        // Apple Music: displayTime = playerTime + lyricOffset (from <audio lyricOffset="..."/>).
        // OpenSubsonic: a positive `offset` also makes lyrics appear sooner.
        let lyricOffsetMs = lyricDocument.map {
            LyricTime.milliseconds(fromSeconds: $0.lyricOffset)
        } ?? 0
        let requestedMs = elapsedMs + structured.offset + lyricOffsetMs
        // Use one clock for line selection and word fill. Absorb only sub-frame-ish
        // timestamp jitter; larger backward corrections are authoritative player resyncs
        // (for example after buffering) and must not leave lyrics running ahead of audio.
        let backwardCorrectionMs = karaokePlaybackMs - requestedMs
        let baseMs = !forceTimelineJump && backwardCorrectionMs > 0 && backwardCorrectionMs <= 120
            ? karaokePlaybackMs : requestedMs
        let detectedSeek = jumpDetector.isJump(mediaMs: Double(baseMs), wallMs: CACurrentMediaTime() * 1000, playing: isPlaying)
        let timelineJumping = detectedSeek || forceTimelineJump
        forceTimelineJump = false
        if timelineTransitionIsJump != timelineJumping { timelineTransitionIsJump = timelineJumping }
        if timelineJumping { timelineJumpRevision &+= 1 }
        let usesLineTimeline = lyricDocument?.timing == .word && !lineTimelineDisplayIndices.isEmpty
        let adjustedMs = baseMs
        let emphasis = emphasisTimeline.update(to: adjustedMs, seeking: timelineJumping)
        let emphasized = Set(emphasis.sounding.compactMap {
            emphasisDisplayIndices.indices.contains($0) ? emphasisDisplayIndices[$0] : nil
        })
        let timedLines = usesLineTimeline
            ? timelineActiveRows(at: adjustedMs, seeking: timelineJumping, emphasized: emphasized)
            : playbackTimeline.activeRows(for: adjustedMs)

        // Row emphasis can move on while a held word in the previous row is still playing.
        let soundingRows: Set<Int> = usesLineTimeline
            ? Set(lineTimeline.state.sounding.map { lineTimelineDisplayIndices[$0] }) : []
        if soundingWordRows != soundingRows { soundingWordRows = soundingRows }

        var newPrimary = timedLines.primary
        var newActive = timedLines.indices

        // Detect a long instrumental gap on EVERY tick. `activeRows` hides the "nothing is
        // singing" state two ways: lines without an `endMs` stay "singing" forever, and its
        // fallback auto-advances to the next line when no line is active. Long gaps therefore
        // never produced an empty `newActive`, so the "…" indicator was never shown.
        if usesLineTimeline { applyTimelineGap(at: adjustedMs) }
        else { applyInstrumentalGapIfNeeded(rows: displayRows, adjustedMs: adjustedMs) }

        // While a long instrumental gap is active, show dots instead of the previous line.
        if instrumentalGapProgress != nil {
            newPrimary = nil
            newActive = []
        }

        let newEmphasis: Set<Int> = instrumentalGapProgress != nil ? [] : emphasized
        if emphasizedLineIndices != newEmphasis { emphasizedLineIndices = newEmphasis }

        // TTML glyphs already render from their own media-clock leaves.
        let newKaraoke = lyricDocument?.timing == .word || !hasKaraokePlayback ? [:] : Self.karaokeByteEnds(
            for: newActive,
            adjustedMs: adjustedMs,
            rows: displayRows
        )

        // Line selection, instrumental gaps and word fill share the filtered clock.
        if karaokePlaybackMs != adjustedMs {
            if adjustedMs < karaokePlaybackMs { lastPresentedLyricFrameMs = nil }
            let now = CACurrentMediaTime()
            let expected = LyricPresentationClock.time(sampleMs: karaokeFrameTimeMs,
                sampledAt: karaokeSampleHostTime, now: now, advancing: isPlaying,
                predictionLimitMs: lyricFramePredictionLimitMs)
            karaokeFrameTimeMs = LyricPresentationClock.reconcile(sampleMs: adjustedMs,
                expectedMs: expected, seeking: timelineJumping)
            karaokeSampleHostTime = now
            karaokePlaybackMs = adjustedMs
        }

        if newPrimary != currentLineIndex { currentLineIndex = newPrimary }
        var newScrollFocus = newPrimary
        if !timelineJumping, let cue = upcomingLineScrollCue(after: adjustedMs), adjustedMs >= cue.time {
            newScrollFocus = cue.index
        }
        if newScrollFocus != scrollLineIndex { scrollLineIndex = newScrollFocus }
        if newActive != activeLineIndices { activeLineIndices = newActive }
        if newKaraoke != karaokeByteEnds { karaokeByteEnds = newKaraoke }
    }

    private func upcomingLineScrollCue(after milliseconds: Int) -> (index: Int, time: Int)? {
        guard lyricDocument?.timing == .line, !hasKaraokePlayback, !hasInstrumentalGap,
              isPlaying, followState == .followingPlayback,
              lyricSeekTargetMs == nil, playerState.pendingSeekPosition == nil else { return nil }
        return playbackTimeline.upcomingLineScrollCue(after: milliseconds)
    }

    func rebuildLineTimeline() {
        let emphasis = LyricEmphasisTiming.entries(rows: displayRows)
        emphasisDisplayIndices = emphasis.map(\.index)
        emphasisTimeline = LyricLineTimeline(spans: emphasis.map { .init(start: $0.start, end: $0.end) })
        let entries = displayRows.enumerated().compactMap { index, row -> (Int, LyricLineTimeline.Span)? in
            row.soundingBounds.map { (index, $0) }
        }.sorted { $0.1.start == $1.1.start ? $0.0 < $1.0 : $0.1.start < $1.1.start }
        lineTimelineDisplayIndices = entries.map(\.0)
        lineTimeline = LyricLineTimeline(spans: entries.map(\.1))
        jumpDetector.reset()
        forceTimelineJump = true
    }

    private func timelineActiveRows(at time: Int, seeking: Bool, emphasized: Set<Int>) -> (primary: Int?, indices: Set<Int>) {
        let snapshot = lineTimeline.update(to: time, seeking: seeking)
        // Spans include embedded chorus in their end time for instrumental gap detection.
        // Lead word fill expires at either the lead's own end or its next phrase.
        let indices = Set(snapshot.sounding.compactMap { entry -> Int? in
            guard lineTimelineDisplayIndices.indices.contains(entry) else { return nil }
            let index = lineTimelineDisplayIndices[entry]
            let row = displayRows[index]
            return row.isSecondaryAgent || (time < (row.endMs ?? time) && emphasized.contains(index))
                ? index : nil
        })
        guard !snapshot.finished else { return (nil, indices) }
        let focus = playbackTimeline.latestStartedLead(at: time)
            ?? indices.min()
            ?? (lineTimelineDisplayIndices.indices.contains(snapshot.anchor) ? lineTimelineDisplayIndices[snapshot.anchor] : nil)
        return (focus, indices)
    }

    private func applyTimelineGap(at time: Int) {
        guard let gap = lineTimeline.state.gap, lineTimeline.state.showsGapIndicator else {
            clearInstrumentalGap(); return
        }
        instrumentalGapStartMs = gap.start
        instrumentalGapEndMs = gap.end
        instrumentalGapAfterIndex = gap.previousLine >= 0 && lineTimelineDisplayIndices.indices.contains(gap.previousLine)
            ? lineTimelineDisplayIndices[gap.previousLine] : nil
        let progress = Double(time - gap.start) / Double(max(1, gap.end - gap.start))
        if abs((instrumentalGapProgress ?? -1) - progress) > 0.005 { instrumentalGapProgress = progress }
    }

    /// Only text renderers extrapolate between ticks. Cache the last frame without
    /// publishing state so a late tick or a pause cannot undo visible word progress.
    func presentationTimeMs(at hostTime: CFTimeInterval = CACurrentMediaTime()) -> Int {
        let advancing = isShown && isActive && isPlaying
            && lyricSeekTargetMs == nil && playerState.pendingSeekPosition == nil
        let time = LyricPresentationClock.time(sampleMs: karaokeFrameTimeMs,
            sampledAt: karaokeSampleHostTime, now: hostTime, advancing: advancing,
            previousMs: lastPresentedLyricFrameMs, predictionLimitMs: lyricFramePredictionLimitMs)
        lastPresentedLyricFrameMs = time
        return time
    }

    private var lyricFramePredictionLimitMs: Int {
        LumaPerformance.budget.lyricFramePredictionLimitMs(karaokePlayback: hasKaraokePlayback)
    }

    func clearLineHighlight() {
        currentLineIndex = nil
        scrollLineIndex = nil
        activeLineIndices = []
        emphasizedLineIndices = []
        soundingWordRows = []
        karaokeByteEnds = [:]
        karaokePlaybackMs = 0
        karaokeFrameTimeMs = 0
        lastPresentedLyricFrameMs = nil
    }

    nonisolated static func karaokeByteEnds(
        for indices: Set<Int>,
        adjustedMs: Int,
        rows: [LyricDisplayRow]
    ) -> [Int: Int] {
        guard !indices.isEmpty else { return [:] }
        var result: [Int: Int] = [:]
        for index in indices {
            guard rows.indices.contains(index) else { continue }
            if let byteEnd = LyricKaraokeTiming.activeByteEnd(
                in: rows[index].cueLine,
                adjustedMs: adjustedMs
            ) {
                result[index] = byteEnd
            }
        }
        return result
    }

    private func clearInstrumentalGap() {
        if instrumentalGapProgress != nil || instrumentalGapAfterIndex != nil {
            instrumentalGapProgress = nil
            instrumentalGapAfterIndex = nil
        }
    }

    /// Intro / bridge / outro only: show a filling "…" when the wait is an outlier vs this song’s normal spacing.
    private func applyInstrumentalGapIfNeeded(
        rows: [LyricDisplayRow],
        adjustedMs: Int
    ) {
        _ = rows
        let timed = instrumentalTimedLeads
        guard timed.count >= 2 else {
            clearInstrumentalGap()
            return
        }

        let typicalGap = instrumentalTypicalGapMs
        let outlierThreshold = max(
            Self.instrumentalGapAbsoluteFloorMs,
            Int(Double(typicalGap) * Self.instrumentalGapMedianMultiplier)
        )

        // Upper bound: word highlighting ticks frequently, even in long TTML documents.
        var low = 0
        var high = timed.count
        while low < high {
            let middle = low + (high - low) / 2
            if timed[middle].startMs <= adjustedMs { low = middle + 1 }
            else { high = middle }
        }
        let upcoming = low < timed.count ? timed[low] : nil
        let previous = low > 0 ? timed[low - 1] : nil

        let gapStart: Int
        let gapEnd: Int
        let afterIndex: Int?

        if let upcoming {
            // Intro (no previous yet) or mid-song bridge.
            if let previous {
                gapStart = previous.startMs
                afterIndex = previous.index
            } else {
                guard upcoming.startMs >= Self.instrumentalGapAbsoluteFloorMs else {
                    clearInstrumentalGap()
                    return
                }
                gapStart = 0
                afterIndex = nil
            }
            gapEnd = upcoming.startMs
        } else {
            // Outro / trailing instrumental: keep the last lyric — do not show "…" after the final line.
            clearInstrumentalGap()
            return
        }

        let gapLength = gapEnd - gapStart
        // Intro gaps only need to clear the absolute floor — the song's typical
        // line spacing hasn't been established yet.
        let minGap = (previous == nil) ? Self.instrumentalGapAbsoluteFloorMs : outlierThreshold
        guard gapLength >= minGap else {
            clearInstrumentalGap()
            return
        }

        // Respect an explicit TTML end. LRC only has line starts, so estimate a
        // conservative vocal duration from both phrase length and the interval. The
        // old fixed ~2.5 s hold changed to dots while the phrase was still being sung.
        let enterGapAt: Int
        if let previous,
           rows.indices.contains(previous.index) {
            let row = rows[previous.index]
            if row.preservesSourceTiming,
               let explicitEnd = row.endMs,
               explicitEnd > previous.startMs,
               explicitEnd < gapEnd {
                enterGapAt = explicitEnd
            } else {
                let visibleCharacterCount = row.text.unicodeScalars.reduce(into: 0) { count, scalar in
                    if !CharacterSet.whitespacesAndNewlines.contains(scalar) { count += 1 }
                }
                let textEstimate = 1_200 + visibleCharacterCount * 180
                let proportionalEstimate = Int(Double(gapLength) * 0.55)
                let hold = min(
                    Self.instrumentalGapMaximumHoldMs,
                    max(Self.instrumentalGapMinimumHoldMs, max(textEstimate, proportionalEstimate))
                )
                enterGapAt = previous.startMs + hold
            }
        } else {
            enterGapAt = gapStart
        }
        guard gapEnd - enterGapAt >= Self.instrumentalGapMinimumVisibleMs else {
            clearInstrumentalGap()
            return
        }
        guard adjustedMs >= enterGapAt, adjustedMs < gapEnd else {
            clearInstrumentalGap()
            return
        }

        // Fill 0→1 from when "…" appears until the next lyric — do NOT hide early
        // when a few seconds remain (that left the dots stuck ~2/3 full).
        let fillLength = gapEnd - enterGapAt
        guard fillLength > 0 else {
            clearInstrumentalGap()
            return
        }
        instrumentalGapStartMs = enterGapAt
        instrumentalGapEndMs = gapEnd
        let progress = min(1, max(0, Double(adjustedMs - enterGapAt) / Double(fillLength)))
        instrumentalGapAfterIndex = afterIndex
        if abs((instrumentalGapProgress ?? -1) - progress) > 0.005 {
            instrumentalGapProgress = progress
        } else if instrumentalGapProgress == nil {
            instrumentalGapProgress = progress
        }
    }

    func rebuildInstrumentalGapCache() {
        instrumentalTimedLeads = displayRows.enumerated().compactMap { index, row -> (Int, Int)? in
            guard let start = row.startMs else { return nil }
            let blank = row.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            guard !blank, !row.isSecondaryAgent else { return nil }
            return (index, start)
        }
        instrumentalTimedLeads.sort { $0.startMs == $1.startMs ? $0.index < $1.index : $0.startMs < $1.startMs }
        let starts = instrumentalTimedLeads.map(\.1)
        instrumentalTypicalGapMs = Self.medianPositiveGapMs(in: starts)
    }

    /// Median positive delta between consecutive timestamps — the song’s “normal” line spacing.
    nonisolated private static func medianPositiveGapMs(in starts: [Int]) -> Int {
        // `1..<sorted.count` traps when count == 0 (`1..<0`). Unsynced / notFound-adjacent
        // loads can seed rows with no timed leads — never build an inverted range.
        guard starts.count >= 2 else { return Self.instrumentalGapAbsoluteFloorMs }
        let sorted = starts.sorted()
        var gaps: [Int] = []
        gaps.reserveCapacity(sorted.count - 1)
        for index in 1..<sorted.count {
            let gap = sorted[index] - sorted[index - 1]
            if gap > 0 { gaps.append(gap) }
        }
        guard !gaps.isEmpty else { return Self.instrumentalGapAbsoluteFloorMs }
        gaps.sort()
        return gaps[gaps.count / 2]
    }

    // MARK: Timer

    func synchronizeSeekClock(to seconds: TimeInterval) {
        guard seconds.isFinite else { return }
        ignoreStalePositionUntil = 0
        forceTimelineJump = true
        observedTrackRestartRevision = playerState.trackRestartRevision
        lastPresentedLyricFrameMs = nil
        wasPositionPinnedForSeek = playerState.pendingSeekPosition != nil || lyricSeekTargetMs != nil
        let target = LyricTime.milliseconds(fromSeconds: max(0, seconds))
        lastPositionSampleMs = target
        lastPositionSampleAt = CACurrentMediaTime()
        lastDisplayedPositionMs = target
        // Explicit seeks must bypass the <=120 ms jitter filter, including tiny backward ones.
        if case .loaded(let structured) = state {
            let offset = lyricDocument.map { LyricTime.milliseconds(fromSeconds: $0.lyricOffset) } ?? 0
            karaokePlaybackMs = target + structured.offset + offset
        }
        karaokeFrameTimeMs = karaokePlaybackMs
        karaokeSampleHostTime = CACurrentMediaTime()
        update(elapsedMs: target)
    }

    var isPlaying: Bool {

        playerState.playbackState == .playing
    }

    /// Paused by the listener — not loading, buffering or recovering, which keep the
    /// lyrics at full strength so a stall does not read as a pause.
    var isPaused: Bool {
        playerState.playbackState == .paused
    }


    func setVisible(_ visible: Bool, owner: UUID? = nil) {
        if let owner {
            if visible { visibilityOwners.insert(owner) }
            else { visibilityOwners.remove(owner) }
        } else {
            legacyVisibility = visible
        }
        let shown = legacyVisibility || !visibilityOwners.isEmpty
        guard shown != isShown else {
            if shown, trackingTask == nil { reconcileTracking() }
            return
        }
        isShown = shown
        jumpDetector.reset()
        if shown { forceTimelineJump = true }
        if !shown {

            resumeTask?.cancel()
            resumeTask = nil
            positionSyncTask?.cancel()
            positionSyncTask = nil
            isAwaitingFreshPosition = false
            // Cancel provider work, not a document load or authored-layer selection.
            if isTranslating || translationTask != nil || appleTranslationTimeoutTask != nil {
                invalidateTranslationWork()
            }
            resumeTranslationTask?.cancel()
            resumeTranslationTask = nil
            wasBrowsingBeforeHiding = followState.isBrowsing
            followState = .suspended
            prefersHiddenChrome = false

            stopTimer()

        } else {
            followState = wasBrowsingBeforeHiding ? .userReading : .followingPlayback
            wasBrowsingBeforeHiding = false
            if followState == .userReading { scheduleScrollIdleResume() }
            synchronizeSeekClock(to: playerState.pendingSeekPosition ?? playerState.position)
            scrollRestoreToken += 1
            reconcileTracking()
        }
    }



    /// Forward scene-phase changes from the host view. Backgrounding must stop the
    /// tracking loop — the screen is off, so advancing lyrics/karaoke is wasted CPU.
    func setScenePhase(_ phase: ScenePhase) {
        let active = (phase == .active)
        guard active != isActive else { return }
        isActive = active
        positionSyncTask?.cancel()
        positionSyncTask = nil
        isAwaitingFreshPosition = false
        ignoreStalePositionUntil = 0
        resumeTask?.cancel()
        resumeTask = nil
        followState = active && isShown ? .followingPlayback : .suspended
        jumpDetector.reset()
        if active {
            forceTimelineJump = true
            if isShown {
                // Locking stops both tracking loops while audio keeps playing. Ask the
                // player actor for the audible position before restarting the ticker;
                // the published UI clock may still hold a pre-lock sample.
                isAwaitingFreshPosition = true
                scrollRestoreToken += 1
                positionSyncTask = Task { @MainActor [weak self] in
                    guard let self else { return }
                    let fresh = await self.playerService.currentPlaybackPosition()
                    guard !Task.isCancelled, self.isActive, self.isShown else { return }
                    self.isAwaitingFreshPosition = false
                    self.positionSyncTask = nil
                    self.synchronizeSeekClock(to: fresh
                        ?? self.playerState.pendingSeekPosition ?? self.playerState.position)
                    if fresh != nil {
                        self.ignoreStalePositionUntil = CACurrentMediaTime() + 1.5
                    }
                    self.reconcileTracking()
                }
            }
        }
        reconcileTracking()
    }

    func reconcileTracking() {
        if isAwaitingFreshPosition {
            stopTimer()
            return
        }
        let playbackState = playerState.playbackState
        let changed = lastReconciledPlaybackState != playbackState
        lastReconciledPlaybackState = playbackState
        if isShown && isActive && isPlaying && followsPlayback {
            if trackingTask == nil { startTimer() }
        } else {
            stopTimer()
            if !followsPlayback {
                clearLineHighlight()
                clearInstrumentalGap()
            } else if changed && isShown && isActive {
                // Pause and buffering use the last actual transport position,
                // not a predicted time that may already be ahead of the audio.
                synchronizeSeekClock(to: playerState.pendingSeekPosition ?? playerState.position)
            }
        }
    }



    func startTimer() {
        let observedMs = lyricSeekTargetMs ?? LyricTime.milliseconds(fromSeconds: playerState.pendingSeekPosition ?? playerState.position)
        lastPositionSampleMs = observedMs
        lastPositionSampleAt = transportSampleTime(for: observedMs, now: CACurrentMediaTime())
        // After a seek the engine still reports the pre-seek position for a few ticks.
        // Accept forward progress only when it's close to our displayed time (real progress).
        let delta = observedMs - lastDisplayedPositionMs
        if !justSeeked, delta > 0, delta < 10_000 {
            lastDisplayedPositionMs = observedMs
        }
        justSeeked = false
        // On a new track / large forward jump, interpolatedElapsedMs() will catch up
        // via the monotonic-advance logic.  We do NOT accept backward jumps here.
        // Stay on the MainActor — Timer→Task hops queued behind SwiftUI and made paren cues feel late.
        // Word fill ticks at 30 Hz; line-only lyrics use 10 Hz. Re-read the budget each tick
        // so warm devices back off before thermal throttling starts.
        trackingTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                // Keep the weak owner weak across suspension; a dismissed lyrics
                // screen must not be kept alive by its own tracking task.
                guard let intervalNs = self?.performTrackingTick() else { return }
                try? await Task.sleep(nanoseconds: intervalNs)
            }
        }
    }

    private func performTrackingTick() -> UInt64? {
        let budget = LumaPerformance.lyricsTickIntervalNs(karaokePlayback: hasKaraokePlayback)
        guard isShown, isActive, isPlaying, followsPlayback else { return nil }
        if observedTrackRestartRevision != playerState.trackRestartRevision {
            synchronizeSeekClock(to: playerState.pendingSeekPosition ?? playerState.position)
        } else {
            update(elapsedMs: interpolatedElapsedMs())
        }
        guard lyricSeekTargetMs == nil, playerState.pendingSeekPosition == nil else { return budget }
        // Wake at nearby lyric boundaries without turning line-only timing into a frame loop.
        var nextBoundary = playbackTimeline.nextStart(after: karaokePlaybackMs)
        if let cue = upcomingLineScrollCue(after: karaokePlaybackMs), cue.time > karaokePlaybackMs {
            nextBoundary = min(cue.time, nextBoundary ?? cue.time)
        }
        return LyricScrollCadence.trackingDelay(budget: budget, milliseconds: karaokePlaybackMs,
            nextStart: nextBoundary)
    }

    private func transportSampleTime(for positionMs: Int, now: Double) -> Double {
        let sample = playerState.positionSample
        return LyricPresentationClock.sampledAt(positionMs: positionMs,
            samplePositionMs: sample.map { LyricTime.milliseconds(fromSeconds: $0.position) },
            sampleTime: sample?.hostTime, now: now)
    }

    /// A fresh transport sample can lag behind the bounded estimate already on screen.
    /// Keep the last displayed position until playback catches up. Explicit seeks and
    /// track restarts rebase the clock separately.
    func interpolatedElapsedMs() -> Int {
        if let target = lyricSeekTargetMs ?? playerState.pendingSeekPosition.map({ LyricTime.milliseconds(fromSeconds: $0) }) {
            // File parsers and AVPlayer can publish a stale clock during repositioning.
            // Never scroll back to it, or extrapolate vocals while a seek is still pending.
            lastPositionSampleMs = target
            lastPositionSampleAt = CACurrentMediaTime()
            lastDisplayedPositionMs = target
            wasPositionPinnedForSeek = true
            return target
        }
        let nowMs = LyricTime.milliseconds(fromSeconds: playerState.position)
        let now = CACurrentMediaTime()
        if now < ignoreStalePositionUntil, nowMs < lastPositionSampleMs - 250 {
            // The engine was rebased after unlock but the published clock has not
            // caught up yet. Advance from the engine reference instead of accepting
            // a false rewind to the pre-lock position.
            lastDisplayedPositionMs = LyricPresentationClock.time(sampleMs: lastPositionSampleMs,
                sampledAt: lastPositionSampleAt, now: now, advancing: true,
                previousMs: lastDisplayedPositionMs, predictionLimitMs: 1_500)
            return lastDisplayedPositionMs
        }
        if wasPositionPinnedForSeek || nowMs < lastPositionSampleMs - 250 {
            // A confirmed seek (including a failed seek returning to its origin)
            // or a real transport rewind can move backwards. Never floor it at
            // the previous displayed time or the lyrics can remain stuck ahead.
            wasPositionPinnedForSeek = false
            lastPositionSampleMs = nowMs
            lastPositionSampleAt = now
            lastDisplayedPositionMs = nowMs
            lastPresentedLyricFrameMs = nil
            forceTimelineJump = true
            return nowMs
        }

        if nowMs != lastPositionSampleMs {
            lastPositionSampleMs = nowMs
            lastPositionSampleAt = transportSampleTime(for: nowMs, now: now)
        }

        lastDisplayedPositionMs = LyricPresentationClock.time(sampleMs: nowMs,
            sampledAt: lastPositionSampleAt, now: now, advancing: true,
            previousMs: lastDisplayedPositionMs, predictionLimitMs: LumaPerformance.budget.lyricPositionPredictionLimitMs)
        return lastDisplayedPositionMs
    }



    private func stopTimer() {
        trackingTask?.cancel()
        trackingTask = nil
    }
}
