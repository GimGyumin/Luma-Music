// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import MediaPlayer
import OSLog
import UIKit

extension NowPlayingService {
    // MARK: - Lifecycle

    func start() async {
        if commandsRegistered { return }
        commandsRegistered = true
        originalArtworkObserver = NotificationCenter.default.addObserver(forName: OriginalArtwork.didInstall, object: nil, queue: nil) { [weak self] notification in
            guard let coverID = notification.object as? String else { return }
            Task { await self?.refreshDownloadedArtwork(coverID: coverID) }
        }

        if #available(iOS 27.0, *) {
            // Siri relevance is independent of the system playback session. MediaPlayer
            // alone owns metadata and commands; do not create a second MediaSession.
            nowPlayingEntityPublisher = await MainActor.run { LumaNowPlayingEntityPublisher() }
            await MainActor.run { [weak self, favoritesService, serverState] in
                (NowPlayingMetadataSink.native as? LumaNativeMediaSession)?.apply(nil)
                NowPlayingMetadataSink.native = LumaNativeMediaSession(favorites: favoritesService, identity: {
                    guard let state = serverState, let id = state.activeServer?.id else { return nil }
                    return try? state.requestIdentity(for: id)
                }, action: { [weak self] command in await self?.performNativeCommand(command) })
            }
            installForegroundArtworkRetryObserver()
            return // Native session exclusively owns all iOS 27 remote commands.
        }

        // Register every command handler SYNCHRONOUSLY, on the MAIN THREAD, in ONE atomic block — before any
        // actor suspension and before the first now-playing info is set. MPRemoteCommandCenter is a main-thread
        // API: registering it from the NowPlayingService actor (off-main) let iOS snapshot setSupportedCommands
        // mid-registration — capturing only {Play, Pause} and never re-snapshotting, so Next / Previous /
        // scrubber showed greyed out (partial/random by run = the registration-vs-snapshot race). One
        // main-thread block guarantees the supported set is COMPLETE at iOS's single snapshot. addTarget is what
        // makes a command "supported"; isEnabled (in updateRemoteCommandsAvailability) only greys/ungreys it.
        await MainActor.run {
            let commandCenter = MPRemoteCommandCenter.shared()
            // Button commands carry no payload: each one only enqueues its mapped command,
            // in this registration order.
            let buttonCommands: [(MPRemoteCommand, RemoteCommand)] = [
                (commandCenter.playCommand, .play),
                (commandCenter.pauseCommand, .pause),
                (commandCenter.togglePlayPauseCommand, .toggle),
                // CarPlay / AirPlay receiver / HomePod remotes send `stop` where a phone sends
                // pause. Without a handler that command is reported unsupported and the remote
                // keeps the session in a playing state.
                (commandCenter.stopCommand, .pause),
                (commandCenter.nextTrackCommand, .next),
                (commandCenter.previousTrackCommand, .previous)
            ]
            for (systemCommand, mapped) in buttonCommands {
                systemCommand.addTarget { [weak self] _ in
                    Task { await self?.enqueueRemoteCommand(mapped) }
                    return .success
                }
            }

            commandCenter.changePlaybackPositionCommand.addTarget { [weak self] event in
                guard let positionEvent = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
                let target = positionEvent.positionTime
                Task { await self?.enqueueRemoteCommand(.seek(target)) }
                return .success
            }
        }

        // Retry deferred lock-screen artwork once the app returns to the foreground.
        installForegroundArtworkRetryObserver()
    }

    func performNativeCommand(_ command: RemoteCommand) async {
        enqueueRemoteCommand(command)
        if case .seek = command { await remoteSeekTask?.value }
        else { await remoteCommandTail?.value }
    }

    /// Framework command cancellation must not cancel the accepted seek operation.
    /// Both native and legacy system controls use this service-owned, coalesced task.
    func seekFromSystem(to position: Double) async {
        enqueueRemoteCommand(.seek(position))
        let seek = remoteSeekTask
        await seek?.value
    }

    private func enqueueRemoteCommand(_ command: RemoteCommand) {
        let precedingCommand = remoteCommandTail
        let player = playerService
        remoteSeekTask?.cancel()
        remoteSeekTask = nil
        // A seek gets its own slot so a newer scrub can replace it without dropping
        // transport commands queued on the tail.
        if case .seek(let position) = command {
            remoteSeekTask = Task {
                await precedingCommand?.value
                guard !Task.isCancelled else { return }
                await player.seek(to: position)
            }
            return
        }
        remoteCommandTail = Task {
            await precedingCommand?.value
            guard !Task.isCancelled else { return }
            switch command {
            case .play: await player.resume()
            case .pause: await player.pause()
            case .toggle: await player.togglePlayPause()
            case .next:
                do { try await player.skipToNext() } catch let skipError {
                    Logger.nowPlaying.error("[PLAYBACK] skipToNext failed: \(skipError.logSummary, privacy: .public)")
                }
            case .previous:
                do { try await player.skipToPrevious() } catch let skipError {
                    Logger.nowPlaying.error("[PLAYBACK] skipToPrevious failed: \(skipError.logSummary, privacy: .public)")
                }
            case .seek(let position):
                await player.seek(to: position)
            }
        }
    }

    // MARK: - Remote command availability

    func reassertRemoteCommands() async {
        if #available(iOS 27.0, *) {
            await MainActor.run { (NowPlayingMetadataSink.native as? LumaNativeMediaSession)?.reassert() }
            return
        }
        let isLiveStream = currentSong?.isLiveStream ?? false
        // MPRemoteCommandCenter is main-thread; do not call actor-isolated helpers from MainActor.run.
        await MainActor.run {
            Self.applyLiveStreamAvailability(isLiveStream, to: MPRemoteCommandCenter.shared())
            // Nudge Now Playing center so iOS re-snapshots supported commands after sleep.
            if let info = NowPlayingMetadataSink.info {
                NowPlayingMetadataSink.info = info
            }
        }
        Logger.nowPlaying.debug("[RCC] reassertRemoteCommands isLiveStream=\(isLiveStream, privacy: .public)")
    }

    func updateRemoteCommandsAvailability(isLiveStream: Bool) async {
        if #available(iOS 27.0, *) { return } // Derived from native content/selection.
        await MainActor.run {
            Self.applyLiveStreamAvailability(isLiveStream, to: MPRemoteCommandCenter.shared())
        }
        Logger.nowPlaying.debug(
            "[REMOTE] updateRemoteCommandsAvailability — isLiveStream=\(isLiveStream, privacy: .public) nextEnabled=\(!isLiveStream, privacy: .public)"
        )
    }

    /// Skip, previous and scrubbing are meaningless for a live stream; play, pause and
    /// toggle stay enabled in both modes (always-on), so they are not touched here.
    @MainActor
    private static func applyLiveStreamAvailability(_ isLiveStream: Bool, to commandCenter: MPRemoteCommandCenter) {
        let navigable = !isLiveStream
        commandCenter.nextTrackCommand.isEnabled = navigable
        commandCenter.previousTrackCommand.isEnabled = navigable
        commandCenter.changePlaybackPositionCommand.isEnabled = navigable
    }

    // MARK: - Discord RPC

}

