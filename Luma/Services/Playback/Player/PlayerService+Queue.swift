// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import AudioStreaming
import SwiftSonic
import OSLog
import AVFoundation

import AVFAudio
import UIKit

// Actor-isolated implementation; PlayerService remains the single playback owner.
extension PlayerService {
    // MARK: - Smart Shuffle

    func playSmartShuffle() async throws {
        transportCommandID &+= 1
        let context = playbackContext
        let serverID = await MainActor.run { serverService.state.activeServer?.id }
        guard contextIsCurrent(context) else { return }
        let mix = try await libraryService.smartShuffleQueue(targetSize: 50)
        let accountMatches = await MainActor.run { serverService.state.activeServer?.id == serverID }
        guard contextIsCurrent(context), accountMatches else { return }
        if mix.isEmpty {
            Logger.player.info("Smart shuffle returned empty — library too small or no downloads offline")
            throw LumaError.smartShuffleEmpty
        }

        try await play(tracks: mix, startIndex: 0)
        guard transportCommandID == context.command &+ 1, !Task.isCancelled else { return }
        await commitPresentation(playbackContext) { state in state.isSmartShuffleActive = true; return true }

        Logger.player.info("Started Smart Shuffle session with \(mix.count) tracks")
    }

    func setVolume(_ volume: Float) async {
        // SystemVolumeView owns iOS route volume. This method remains the software-volume
        // path for macOS only, so on iOS the clamped level is computed and dropped.
        _ = min(max(volume, 0), 1)
    }

    func replayGainSettingsDidChange() async {
        let context = playbackContext
        let (track, config) = await MainActor.run { (state.currentPlaybackTrack ?? state.currentTrack, replayGainSettings.config) }
        await applyReplayGain(track: track, config: config, context: context)
        cancelGaplessBridge()
        await ensureGaplessPreparation()
    }

    func crossfadeSettingsDidChange() async {
        let config = await MainActor.run {
            crossfadeSettings.effectiveConfig(blendingBlocked: streamingSettings.blocksTrackBlending)
        }
        guard config != crossfadeConfig else { return }
        crossfadeConfig = config
        gaplessEnabled = config.mode != .off
        cancelGaplessBridge()
        if let streaming = engine as? AudioStreamingPlayerEngine, let currentSource, !systemPlayback.isActive {
            let capture = config.mode == .autoMix && !currentSource.isLiveStream && AutoMixAnalysisStore.analysisAllowed
            streaming.setTransitionAnalysisEnabled(capture, expectedURL: currentSource.url)
        }
        await ensureGaplessPreparation()
    }

    func streamingQualitySettingsDidChange() async {
        let reprepare = StreamContinuityPolicy.shouldReprepareNext(
            preparedSourceIsLocal: gaplessBridge.source?.isLocal,
            preparationInFlight: gaplessPreparationTask != nil || crossfadePrefetcher.isTransferring,
            alreadySelected: gaplessBridge.wasSelected,
            transitionPending: isTrackTransitionPending
        )
        guard reprepare else { return }
        Logger.player.info("[QUALITY] streaming quality changed: re-preparing the next song")
        cancelGaplessBridge()
        await ensureGaplessPreparation()
    }

    func playbackVariantSettingsDidChange() async {
        cancelGaplessBridge()
        nextGaplessPreparationAttempt = .distantPast
        await ensureGaplessPreparation()
    }

    /// Updates the gapless snapshot. Enabling it mid-track arms the bridge immediately (so the
    /// user hears the change on the *next* transition); disabling it flushes any armed entry so a
    /// stale pre-buffer cannot auto-advance into a track the user did not want pre-fetched.
    func gaplessSettingsDidChange() async {
        await crossfadeSettingsDidChange()
    }

    func setAutoExtendEnabled(_ enabled: Bool) async {
        await MainActor.run {
            state.isAutoExtendEnabled = enabled
            UserDefaults.standard.set(enabled, forKey: PlayerService.autoExtendUserDefaultsKey)
        }
        if enabled {
            // Force: don't wait until ≤15 remain — populate the Autoplay section immediately.
            await evaluateAutoExtend(force: true)
        } else {
            cancelAutoExtendFetch()
            await truncateExtensions(while: { !$0.isAutoExtendEnabled })
            await saveSession()
        }
        let stateWord = enabled ? "enabled" : "disabled"
        Logger.player.info("Auto-extend \(stateWord, privacy: .public)")
    }

    // MARK: - Auto-extend

    nonisolated static func allowsAutoExtend(enabled: Bool, repeatMode: RepeatMode, isLive: Bool) -> Bool {
        enabled && repeatMode == .off && !isLive
    }

    func evaluateAutoExtend(force: Bool = false) async {
        // Runs on every track change. Check the cheap guards before hashing the whole
        // queue's IDs on the main actor; most changes never need the exclusion set.
        let (isEnabled, repeatMode, currentRadio, remaining) = await MainActor.run {
            (state.isAutoExtendEnabled, state.repeatMode, state.currentRadio,
             state.queue.count - state.currentIndex - 1)
        }
        guard Self.allowsAutoExtend(enabled: isEnabled, repeatMode: repeatMode, isLive: currentRadio != nil) else { return }
        if autoExtendFetchTask != nil { return }
        // Top up when the intentional tail is short, or when the user just turned Autoplay on.
        guard force || remaining <= 15 else { return }
        let queueIds = await MainActor.run { Set(state.queue.map(\.id)) }
        guard autoExtendFetchTask == nil, !Task.isCancelled else { return }

        Logger.player.info(
            "Auto-extend triggered: \(remaining) tracks remaining force=\(force, privacy: .public), fetching 50 similar"
        )

        let serverID = await MainActor.run { serverService.state.activeServer?.id }
        guard autoExtendFetchTask == nil, !Task.isCancelled else { return }
        autoExtendFetchGeneration &+= 1
        let generation = autoExtendFetchGeneration
        autoExtendFetchTask = Task(priority: .utility) { [weak self] in
            await self?.fetchAutoExtend(excluding: queueIds, serverID: serverID, generation: generation)
        }
    }

    func cancelAutoExtendFetch() {
        autoExtendFetchGeneration &+= 1
        if let inFlight = autoExtendFetchTask {
            inFlight.cancel()
            autoExtendFetchTask = nil
        }
    }

    private func fetchAutoExtend(excluding ids: Set<String>, serverID: UUID?, generation: UInt64) async {
        defer {
            if generation == autoExtendFetchGeneration { autoExtendFetchTask = nil }
        }
        do {
            let tracks = try await libraryService.similarBackfillQueue(targetSize: 50, excludedIds: ids)
            guard generation == autoExtendFetchGeneration, !Task.isCancelled else { return }
            await applyAutoExtend(tracks, serverID: serverID)
        } catch {
            Logger.player.debug("Auto-extend fetch failed: \(error.logSummary, privacy: .public)")
        }
    }

    /// Check current policy and publish the boundary + new tail in one MainActor turn.
    func applyAutoExtend(_ tracks: [DisplayableSong], serverID: UUID?) async {
        let additions = await MainActor.run { () -> [DisplayableSong] in
            guard !Task.isCancelled, state.queue.indices.contains(state.currentIndex),
                  state.isAutoExtendEnabled, state.repeatMode == .off,
                  !state.isLiveStream, serverService.state.activeServer?.id == serverID else { return [] }
            var ids = Set(state.queue.map(\.id))
            let additions = tracks.filter { ids.insert($0.id).inserted }
            guard !additions.isEmpty else { return [] }
            if state.originalQueueEndIndex == nil { state.originalQueueEndIndex = state.queue.count }
            state.queue.append(contentsOf: additions)
            return additions
        }
        if !additions.isEmpty {
            if originalQueueOrder != nil { originalQueueOrder?.append(contentsOf: additions) }
            await saveSession()
        }
    }

    private func truncateExtensions(while shouldTruncate: @MainActor @Sendable (PlayerState) -> Bool) async {
        cancelGaplessBridge()
        let trimmed = await MainActor.run { () -> (kept: Int, playingAutoplay: Bool)? in
            guard shouldTruncate(state), let boundary = state.originalQueueEndIndex else { return nil }
            let kept = min(state.queue.count, max(boundary, state.currentIndex + 1))
            state.queue.removeSubrange(kept...)
            state.originalQueueEndIndex = nil
            return (kept, state.currentIndex >= boundary)
        }
        if let trimmed {
            originalQueueOrder = trimmed.playingAutoplay ? nil : originalQueueOrder.map { Array($0.prefix(trimmed.kept)) }
        }
        await ensureGaplessPreparation()
    }

    // MARK: - Queue management

    func setRepeatMode(_ mode: RepeatMode) async {
        guard await allowedOutsideLiveStream("setRepeatMode") else { return }
        let oldMode = await MainActor.run { state.repeatMode }
        cancelGaplessBridge()
        await MainActor.run { state.repeatMode = mode }
        switch (oldMode == .off, mode == .off) {
        case (true, false):
            // Repeat takes over from Autoplay: drop the auto-added tail.
            cancelAutoExtendFetch()
            await truncateExtensions(while: { $0.repeatMode != .off })
        case (false, true):
            // Back to a finite queue: Autoplay may top it up again.
            await evaluateAutoExtend()
        default:
            break
        }
        await saveSession()
    }

    func toggleShuffle() async {
        guard await allowedOutsideLiveStream("toggleShuffle") else { return }
        cancelGaplessBridge()
        let wasShuffled = await MainActor.run { state.isShuffled }
        if wasShuffled {
            await unshuffleQueue()
        } else {
            await shuffleRemainingQueue()
        }
        await MainActor.run { state.isShuffled = !wasShuffled }
        await saveSession()
    }

    /// Remembers the current order, then shuffles everything after the playing row. The user's
    /// own picks and the Autoplay tail are shuffled separately so the boundary keeps its meaning.
    private func shuffleRemainingQueue() async {
        let (snapshot, playingIndex, autoplayStart) = await MainActor.run {
            (state.queue, state.currentIndex, state.originalQueueEndIndex)
        }
        originalQueueOrder = snapshot
        let firstUpcoming = playingIndex + 1
        guard firstUpcoming < snapshot.count else { return }
        let tailStart = max(firstUpcoming, min(autoplayStart ?? snapshot.count, snapshot.count))
        let picks = snapshot[firstUpcoming..<tailStart].shuffled()
        let autoplay = snapshot[tailStart...].shuffled()
        let reordered = Array(snapshot[..<firstUpcoming]) + picks + autoplay
        await MainActor.run { state.queue = reordered }
    }

    /// Puts the remembered pre-shuffle order back, keeping the playing song selected.
    private func unshuffleQueue() async {
        guard let saved = originalQueueOrder else { return }
        guard let playing = await MainActor.run(body: { state.currentTrack }),
              let playingIndex = saved.firstIndex(where: { $0.id == playing.id }) else { return }
        await MainActor.run {
            state.queue = saved
            state.currentIndex = playingIndex
        }
        originalQueueOrder = nil
    }

    func appendToQueue(_ tracks: [DisplayableSong]) async {
        guard await allowedOutsideLiveStream("appendToQueue") else { return }
        // An append can replace the first track as the armed successor at the repeat-all boundary.
        if await MainActor.run(body: { state.originalQueueEndIndex != nil
            || (state.repeatMode == .all && state.currentIndex == state.queue.count - 1) }) {
            cancelGaplessBridge()
        }
        let insertion = await MainActor.run {
            let boundary = state.originalQueueEndIndex ?? state.queue.count
            let position = min(state.queue.count, max(boundary, state.currentIndex + 1))
            state.queue.insert(contentsOf: tracks, at: position)
            if state.originalQueueEndIndex != nil { state.originalQueueEndIndex = position + tracks.count }
            return position
        }
        if let count = originalQueueOrder?.count {
            originalQueueOrder?.insert(contentsOf: tracks, at: min(insertion, count))
        }
        // The successor may have changed; let gapless preparation look again now.
        nextGaplessPreparationAttempt = .distantPast
        await saveSession()
    }

    func cancelGaplessBridge() {
        crossfadePrefetcher.cancel()
        telemetry.finishGapless(.cancelled)
        gaplessPreparationGeneration &+= 1
        nextGaplessPreparationAttempt = .distantPast
        gaplessPreparationTask?.cancel()
        gaplessPreparationTask = nil
        pendingStreamAutoMix = nil
        systemEngine.cancelQueuedItem()
        // Flush the AudioStreaming pre-queued entry so it can't auto-advance into a track the
        // user just re-ordered around (e.g. "Play Next" inserted before the armed next track).
        if let source = gaplessBridge.source {
            engine.removeFromQueue(url: source.url)
        }
        if let url = preparedCacheLease {
            preparedCacheLease = nil
            Task { [cacheService] in await cacheService.releasePlayback(url: url) }
        }
        gaplessBridge.reset()
    }

    func playNext(_ songs: [DisplayableSong]) async {
        guard await allowedOutsideLiveStream("playNext") else { return }
        let (upcoming, playingIndex) = await MainActor.run { (state.queue, state.currentIndex) }
        guard !upcoming.isEmpty else {
            // Nothing to insert after: the songs simply become the new queue.
            do {
                try await play(tracks: songs, startIndex: 0)
            } catch {
                Logger.player.error("[PLAYBACK] playNext: play() failed on empty queue: \(error.logSummary, privacy: .public)")
            }
            return
        }
        // The immediate next slot is being re-ordered — drop the armed gapless bridge so the
        // engine falls through to skipToNext()/play() and plays the inserted track next.
        cancelGaplessBridge()
        let reportedSlot = min(playingIndex + 1, upcoming.count)
        if let current = upcoming.indices.contains(playingIndex) ? upcoming[playingIndex] : nil,
           let originalIndex = originalQueueOrder?.firstIndex(where: { $0.id == current.id }) {
            originalQueueOrder?.insert(contentsOf: songs, at: originalIndex + 1)
        }
        await MainActor.run {
            let position = min(state.currentIndex + 1, state.queue.count)
            state.queue.insert(contentsOf: songs, at: position)
            if let boundary = state.originalQueueEndIndex {
                state.originalQueueEndIndex = max(boundary, position) + songs.count
            }
        }
        Logger.player.info("Inserted \(songs.count) song(s) at queue position \(reportedSlot)")
        await saveSession()
        guard let leadSong = songs.first else { return }
        let message = songs.count == 1
            ? String(localized: "Playing next", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
            : String(localized: "\(songs.count) songs playing next", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        await showQueueToast(message, coverArtId: leadSong.coverArtId)
    }

    func playNext(_ song: DisplayableSong) async {
        await playNext([song])
    }

    func addToQueue(_ songs: [DisplayableSong]) async {
        guard let leadSong = songs.first else { return }
        guard await allowedOutsideLiveStream("addToQueue") else { return }
        await appendToQueue(songs)
        let message = songs.count == 1
            ? String(localized: "Added to queue", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
            : String(localized: "\(songs.count) songs added to queue", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        await showQueueToast(message, coverArtId: leadSong.coverArtId)
    }

    func addToQueue(_ song: DisplayableSong) async {
        await addToQueue([song])
    }

    /// Confirms a queue edit with the shared toast, showing the first added song's artwork.
    private func showQueueToast(_ message: String, coverArtId: String?) async {
        await MainActor.run {
            toastService.showConfirmation(message, coverArtId: coverArtId)
        }
    }

    /// Queue edits and skips do not apply while a live radio stream plays. Logs the ignored
    /// command and returns `false` in that case, so callers can bail out with a single guard.
    func allowedOutsideLiveStream(_ command: String) async -> Bool {
        let isLive = await MainActor.run { state.isLiveStream }
        if isLive {
            Logger.player.debug("\(command, privacy: .public) ignored — live stream mode")
        }
        return !isLive
    }

    func removeFromQueue(at index: Int) async {
        cancelGaplessBridge()
        let changed = await MainActor.run { () -> Bool in
            guard !state.isLiveStream, state.queue.indices.contains(index), index != state.currentIndex else { return false }
            state.queue.remove(at: index)
            if state.currentIndex > index { state.currentIndex -= 1 }
            if let boundary = state.originalQueueEndIndex, index < boundary {
                state.originalQueueEndIndex = max(boundary - 1, state.currentIndex + 1)
            }
            return true
        }
        if changed { originalQueueOrder = nil; await saveSession() }
    }

    /// Clears the queue's played rows and the account's durable play history.
    /// Callers confirm first (UI alert, Siri confirmation).
    func clearQueueHistory() async {
        if let playHistory, let serverId = await MainActor.run(body: { serverService.state.activeServer?.id }) {
            await playHistory.clear(serverId: serverId)
        }
        cancelGaplessBridge()
        let changed = await MainActor.run { () -> Bool in
            let currentIndex = state.currentIndex
            guard !state.isLiveStream, currentIndex > 0, state.queue.indices.contains(currentIndex) else { return false }
            state.queue.removeFirst(currentIndex)
            if let boundary = state.originalQueueEndIndex {
                state.originalQueueEndIndex = max(boundary - currentIndex, 1)
            }
            state.currentIndex = 0
            return true
        }
        if changed { originalQueueOrder = nil; await saveSession() }
    }

    func clearUpNext() async {
        cancelGaplessBridge()
        let changed = await MainActor.run { () -> Bool in
            let currentIndex = state.currentIndex
            guard !state.isLiveStream, state.queue.indices.contains(currentIndex),
                  currentIndex + 1 < state.queue.count else { return false }
            state.queue = Array(state.queue.prefix(currentIndex + 1))
            state.originalQueueEndIndex = nil
            return true
        }
        if changed { originalQueueOrder = nil; await saveSession() }
    }

    func moveInQueue(fromIndex: Int, toIndex: Int) async {
        cancelGaplessBridge()
        let changed = await MainActor.run { () -> Bool in
            guard !state.isLiveStream, state.queue.indices.contains(fromIndex),
                  (0...state.queue.count).contains(toIndex), fromIndex != toIndex else { return false }
            let playing = state.currentIndex
            let moved = state.queue.remove(at: fromIndex)
            // `toIndex` addresses the gap before removal; past the source row it shifts left by one.
            let landing = toIndex > fromIndex ? toIndex - 1 : toIndex
            state.queue.insert(moved, at: landing)
            if fromIndex == playing {
                state.currentIndex = landing
            } else if fromIndex < playing, toIndex > playing {
                state.currentIndex = playing - 1
            } else if fromIndex > playing, toIndex <= playing {
                state.currentIndex = playing + 1
            }
            return true
        }
        if changed { originalQueueOrder = nil; await saveSession() }
    }
}
