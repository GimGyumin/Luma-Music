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
    // MARK: - Scrobble

    func cancelPendingScrobble() {
        if let playingNow = playingNowTask {
            playingNow.cancel()
            playingNowTask = nil
        }
        periodicPlaybackReportTask?.cancel()
        periodicPlaybackReportTask = nil
        trackMetadataTask?.cancel()
        trackMetadataTask = nil
    }

    func checkScrobbleThreshold(snapshot: ProgressTickSnapshot? = nil) async {
        // A track change is in flight: the accumulated time still belongs to the outgoing track,
        // so attributing it to the incoming one would scrobble the wrong song.
        guard !isTrackTransitionPending, !listeningSession.hasScrobbled else { return }
        let context = playbackContext
        let currentSong: DisplayableSong?
        let currentAccount: ServerSnapshot?
        if let tick = currentTickSnapshot(snapshot) {
            (currentSong, currentAccount) = (tick.currentTrack, tick.activeServer)
        } else {
            (currentSong, currentAccount) = await MainActor.run { (state.currentTrack, serverService.state.activeServer) }
        }
        guard let song = currentSong, let account = currentAccount else { return }
        guard contextIsCurrent(context), !isTrackTransitionPending else { return }
        fireScrobbleIfThresholdMet(song: song, account: account)
    }

    private func fireScrobbleIfThresholdMet(song: DisplayableSong, account: ServerSnapshot) {
        guard Self.isListeningHistoryEnabled else { return }
        let songId = currentSource?.playbackSong?.id ?? song.id
        guard listeningSession.crossesScrobbleThreshold(trackDuration: song.duration) else { return }
        let listenStart = listeningSession.trackStart ?? Date()
        let session = listeningSession.id
        // Server scrobble and ListenBrainz are independent; neither waits on the other.
        Task { [library = libraryService] in
            await library.submitListen(session: session, track: songId, date: listenStart, account: account)
        }
        Task { [listenBrainz = listenBrainzService] in
            await listenBrainz.notifyScrobbleThreshold(song: song, startDate: listenStart)
        }
    }

    func cancelPendingCacheDownload() {
        if let cacheTransfer = cacheDownloadTask {
            cacheTransfer.cancel()
            cacheDownloadTask = nil
        }
        cacheDownloadID = nil
        // These requests were started by playback, not by the user's Downloads
        // screen. Release their bandwidth on underrun, selection or stop.
        for work in automaticDownloadWork.values { work.task.cancel() }
        automaticDownloadWork.removeAll()
        automaticDownloadTasks.removeAll()
        // The cancelled transfer must be retried by the periodic check.
        automaticDownloadMarker = nil
    }

    // MARK: - Play history (queue screen)

    /// Audible time before an occurrence enters history: long enough to prove the
    /// audio actually started, short enough that a quick skip is still remembered.
    nonisolated static let playHistoryMinimumSeconds: TimeInterval = 2

    /// One durable history row per real playback occurrence. Called from the
    /// progress loop, so it only runs while audio is advancing; the session ID
    /// survives seek, pause, reconnect, route changes and gapless preload.
    func recordPlayHistoryIfNeeded() async {
        guard let playHistory, Self.isListeningHistoryEnabled, !isTrackTransitionPending else { return }
        let session = listeningSession.id
        guard historyLoggedSessionID != session,
              listeningSession.listenedDuration >= Self.playHistoryMinimumSeconds else { return }
        let context = playbackContext
        let (song, serverId) = await MainActor.run { (state.currentTrack, serverService.state.activeServer?.id) }
        guard let song, let serverId, contextIsCurrent(context), !isTrackTransitionPending,
              listeningSession.id == session, historyLoggedSessionID != session else { return }
        historyLoggedSessionID = session
        let playedID = currentSource?.playbackSong?.id
        let start = listeningSession.trackStart ?? Date()
        await playHistory.recordStart(sessionID: session, serverId: serverId, song: song,
                                      playedTrackId: playedID, playedAt: start)
    }

    // MARK: - Stats recording

    func recordCurrentTrackPlayback(
        trigger: String = "unknown",
        overridingTrack: DisplayableSong? = nil
    ) async {
        guard Self.isListeningHistoryEnabled else { return }
        // Capture the outgoing counters before any suspension or track publication.
        let context = playbackContext
        let recordingID = listeningSession.id
        guard listeningSession.recordedID != recordingID else { return }
        let startedAt = listeningSession.trackStart
        let completed = wasTrackCompletedNaturally
        let listenedSeconds = listeningSession.listenedDuration
        if historyLoggedSessionID == recordingID, let playHistory {
            // A SwiftData fetch + save used to sit between a skip and the next engine start.
            // The occurrence ID and counters are captured above, so ordering is all it needs.
            let previousWrite = historyWriteTask
            historyWriteTask = Task {
                await previousWrite?.value
                await playHistory.finish(sessionID: recordingID, listenedSeconds: listenedSeconds, completed: completed)
            }
        }
        // A quick skip is never a stats event; decide that before any main-actor hop.
        guard let startedAt else { return }
        guard listenedSeconds >= 30 else {
            Logger.player.debug("[STATS] Skip — durationListened=\(listenedSeconds)s < 30s")
            return
        }
        let (recordedTrack, replayServerID) = await MainActor.run {
            (overridingTrack ?? state.currentTrack, serverService.state.activeServer?.localReplayID)
        }
        guard let played = recordedTrack, let serverId = replayServerID else { return }

        guard context == playbackContext, listeningSession.recordedID != recordingID else { return }
        listeningSession.recordedID = recordingID
        let event = PlaybackEventDTO(
            id: recordingID,
            trackId: played.id, trackTitle: played.title,
            albumId: played.albumId, albumTitle: played.albumName,
            artistId: played.artistId, artistName: played.artist ?? "",
            genre: played.genre,
            timestamp: startedAt,
            durationListened: listenedSeconds,
            trackDuration: played.duration,
            wasCompleted: completed,
            serverId: serverId
        )
        // Persistence is ordered, but no longer holds up audio startup. The immutable DTO
        // keeps delayed writes attributed to the outgoing song, never the newly visible one.
        let previousWrite = historyWriteTask
        historyWriteTask = Task { [stats = statsService] in
            await previousWrite?.value
            await stats.recordPlayback(event, trigger: trigger)
        }
    }

    // MARK: - Cache download helpers

    func downloadAndCache(
        songId: String,
        serverId: UUID,
        streamURL: URL,
        customHeaders: [String: String],
        using session: URLSession
    ) async throws {
        // A setting change may land while a transfer is already in flight.
        guard Self.isAutomaticCacheEnabled else { throw CancellationError() }
        var request = URLRequest(url: streamURL)
        for (field, value) in customHeaders { request.setValue(value, forHTTPHeaderField: field) }

        let identity = try await MainActor.run { try serverService.state.requestIdentity(for: serverId) }
        let key = MediaTransferKey(accountID: serverId, revision: identity.revision, songID: songId, request: request)
        let transferRequest = request
        try await transferCoordinator.cache(key) { [cacheService] in
            let (downloadedFile, response) = try await session.download(for: transferRequest)
            defer { try? FileManager.default.removeItem(at: downloadedFile) }

            guard let status = (response as? HTTPURLResponse)?.statusCode, (200...299).contains(status) else {
                throw HTTPTransferFailure(response: response, stage: "audio cache response")
            }

            try AudioResponseValidator.validate(fileAt: downloadedFile, response: response,
                                                songId: songId, logger: Logger.cache)

            try Task.checkCancellation()
            let contentType = response.mimeType ?? Self.fallbackAudioMIMEType(for: streamURL)

            // The user may have turned Automatic Downloads off while this
            // transfer was in flight. Do not add a new cache entry after that.
            guard Self.isAutomaticCacheEnabled else { throw CancellationError() }

            let cachedURL = try await cacheService.storeTransferred(
                fileAt: downloadedFile, forSongId: songId,
                serverId: serverId, mimeType: contentType,
                key: key
            )

            Logger.player.info("Cached '\(songId, privacy: .public)'")
            return try CachedMediaTransfer(url: cachedURL, response: response)
        }
    }

    /// Used only when the server sends no MIME type: the URL's extension names the audio
    /// subtype, and an extensionless stream route is treated as MP3.
    private nonisolated static func fallbackAudioMIMEType(for streamURL: URL) -> String {
        let fileExtension = streamURL.pathExtension
        return fileExtension.isEmpty ? "audio/mpeg" : "audio/\(fileExtension)"
    }
}
