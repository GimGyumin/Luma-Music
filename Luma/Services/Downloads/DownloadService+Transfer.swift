// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import CryptoKit
import SwiftData
import SwiftSonic
import OSLog
import Synchronization

extension DownloadService {
    func downloadOriginal(song: Song, serverId: UUID) async throws {
        try await download(song: song, serverId: serverId, formatOverride: .flacOriginal)
    }

    /// Downloads and records only the audio payload. Album downloads call this path so artwork
    /// can be planned once for the whole album: the shared album cover is fetched once and only
    /// tracks with a different cover-art ID add another request.
    func downloadAudio(song: Song, serverId: UUID, albumCoverArtID: String?, generation: UInt64, formatOverride: CacheFormat? = nil) async throws {
        try checkDownloadGeneration(generation)
        let songID = song.id
        let wantsOriginal = formatOverride == .flacOriginal
        let alreadyDownloaded = wantsOriginal
            ? await downloadedOriginalURL(forSongId: songID, serverId: serverId) != nil
            : await isDownloaded(songId: songID, serverId: serverId)
        if alreadyDownloaded {
            Logger.download.debug("Song '\(songID, privacy: .public)' already downloaded — skipping.")
            return
        }
        try checkDownloadGeneration(generation)

        let flightKey = downloadKey(songId: songID, serverId: serverId)
        let joined = try await performSharedAudioDownload(key: flightKey) {
            try await self.checkDownloadGeneration(generation)
            try await self.transferSong(song, serverId: serverId,
                albumCoverArtID: albumCoverArtID, formatOverride: formatOverride)
        }
        try checkDownloadGeneration(generation)
        // An in-flight AAC download cannot satisfy an explicit original request.
        if joined, wantsOriginal,
           await downloadedOriginalURL(forSongId: songID, serverId: serverId) == nil {
            try await downloadAudio(song: song, serverId: serverId, albumCoverArtID: albumCoverArtID,
                                    generation: generation, formatOverride: formatOverride)
        }
    }

    /// Returns whether this caller joined an existing transfer. Ownership follows
    /// consumers, so cancelling playback work preserves a simultaneous user save.
    @discardableResult
    func performSharedAudioDownload(key: String, operation: @escaping @Sendable () async throws -> Void) async throws -> Bool {
        if Task.isCancelled { throw CancellationError() }
        let consumer = UUID()
        // Join a live transfer for the same key; a cancelled one is replaced below.
        if var running = audioFlights[key], !running.task.isCancelled {
            running.consumers.insert(consumer)
            audioFlights[key] = running
            try await awaitSharedDownload(running, key: key, consumer: consumer)
            return true
        }

        let flightID = UUID()
        let transfer = Task<Void, Error> {
            defer { if self.audioFlights[key]?.id == flightID { self.audioFlights[key] = nil } }
            if Task.isCancelled { throw CancellationError() }
            try await operation()
        }
        let flight = Flight(id: flightID, task: transfer, consumers: [consumer])
        audioFlights[key] = flight
        try await awaitSharedDownload(flight, key: key, consumer: consumer)
        return false
    }

    func audioDownloadConsumerCount(key: String) -> Int { audioFlights[key]?.consumers.count ?? 0 }

    private func transferSong(_ song: Song, serverId: UUID, albumCoverArtID: String?,
                              formatOverride: CacheFormat?) async throws {
        let attempt = activity.begin(song.id, server: serverId)
        defer { activity.end(song.id, server: serverId, attempt: attempt) }
        let identity = try await MainActor.run { try serverService.state.requestIdentity(for: serverId) }
        let credentials = try await serverService.activeCredentials()
        let sonic = try await serverService.makeSwiftSonicClient()
        if Task.isCancelled { throw CancellationError() }
        guard await MainActor.run(body: { serverService.state.requestIsCurrent(identity) }) else {
            throw CancellationError()
        }
        let formatRaw = UserDefaults.standard.string(forKey: "luma.streaming.download")
        // Download quality is an explicit encoding instruction, including for spatial/ambiguous
        // catalog metadata. Automatic/original already request raw bytes in the switch below.
        let requestedFormat = formatOverride ?? StreamingSettings.effectiveFormat(
            CacheFormat(rawValue: formatRaw ?? "") ?? .matchStream,
            losslessEnabled: UserDefaults.standard.object(forKey: StreamingSettings.losslessAudioKey) as? Bool ?? true
        )
        var mediaURL: URL?
        var expectedOriginalSize: Int64?
        var originalContainer: String?
        switch requestedFormat {
        case .flacOriginal:
            if let jellyfinService,
               let jellyfinID = NavidromeJellyfinIDCodec.jellyfinGUID(fromCanonicalID: song.id) {
                let source = try? await jellyfinService.perform(feature: .originalFile) { client -> JellyfinOriginalDownloadSource? in
                    let playbackInfo = try await client.playbackInfo(itemID: jellyfinID)
                    guard let url = client.downloadURL(itemID: jellyfinID)
                        ?? client.originalFileURL(itemID: jellyfinID) else { return nil }
                    return JellyfinOriginalDownloadSource(
                        url: url,
                        expectedSize: playbackInfo.mediaSources.first?.containerSize,
                        container: playbackInfo.mediaSources.first?.container
                    )
                }
                mediaURL = source?.url
                expectedOriginalSize = source?.expectedSize
                originalContainer = source?.container
            } else {
                mediaURL = nil
            }
            if mediaURL == nil {
                mediaURL = sonic.streamURL(id: song.id, format: "raw")
            }
        case .matchStream:
            mediaURL = sonic.streamURL(id: song.id, format: "raw")
        default:
            mediaURL = sonic.streamURL(
                id: song.id,
                maxBitRate: requestedFormat.subsonicMaxBitRate,
                format: requestedFormat.subsonicFormat
            )
        }
        guard let mediaURL else { throw LumaError.mediaNotFound(songId: song.id) }

        var request = URLRequest(url: mediaURL)
        for (header, value) in credentials.customHeaders {
            request.setValue(value, forHTTPHeaderField: header)
        }

        let intent = BackgroundDownloadJournal.Record(song: song, serverID: serverId,
            format: requestedFormat, albumCoverArtID: albumCoverArtID,
            expectedOriginalSize: expectedOriginalSize, originalContainer: originalContainer)
        guard await MainActor.run(body: { serverService.state.requestIsCurrent(identity) }), !Task.isCancelled else {
            throw CancellationError()
        }
        let key = MediaTransferKey(accountID: serverId, revision: identity.revision, songID: song.id, request: request)
        let transferRequest = request
        try await transferCoordinator.permanent(key) { [weak self] cached in
            guard let self else { throw CancellationError() }
            try await self.performCoordinatedDownload(intent, request: transferRequest, cached: cached,
                                                      identity: identity, attempt: attempt)
        }
    }

    private func performCoordinatedDownload(_ intent: BackgroundDownloadJournal.Record, request: URLRequest,
                                            cached: CachedMediaTransfer?, identity: ServerRequestIdentity,
                                            attempt: UUID) async throws {
        guard await MainActor.run(body: { serverService.state.requestIsCurrent(identity) }), !Task.isCancelled else {
            throw CancellationError()
        }
        let song = intent.song
        let serverId = intent.serverID
        let key = MediaTransferKey(accountID: serverId, revision: identity.revision, songID: song.id, request: request)
        let persisted = cached == nil ? await cacheService?.completedTransfer(for: key) : nil
        let reusable = cached ?? persisted
        if let reusable, let copy = await reusable.copyForInstallation() {
            defer { try? FileManager.default.removeItem(at: copy) }
            if Task.isCancelled { throw CancellationError() }
            try journal.insert(intent)
            let staged = try journal.stage(id: intent.id, file: copy, response: reusable.response)
            try await installDownloadedAudio(intent, tempURL: staged, response: reusable.response, identity: identity, transferKey: key)
            journal.remove(intent.id)
            return
        }
        publish(progress: DownloadProgress(
            songId: song.id, serverId: serverId, progress: 0, totalBytes: nil, receivedBytes: 0
        ))

        let progressSink = progressFeed
        let progressSongId = song.id
        let progressServerId = serverId
        let (tempURL, response): (URL, URLResponse)
        try journal.insert(intent)
        (tempURL, response) = try await backgroundDownloads.download(
            request: request,
            clientKey: downloadKey(songId: song.id, serverId: serverId),
            recoveryID: intent.id,
            onProgress: { [activity] received, total in
                activity.update(progressSongId, server: progressServerId, attempt: attempt,
                                received: received, total: total)
                let fraction: Double
                if let total, total > 0 {
                    fraction = min(1.0, Double(received) / Double(total))
                } else {
                    fraction = 0
                }
                progressSink?.yield([
                    DownloadProgress(
                        songId: progressSongId,
                        serverId: progressServerId,
                        progress: fraction,
                        totalBytes: total,
                        receivedBytes: received
                    )
                ])
            }
        )

        guard Self.isSuccessfulHTTP(response) else {
            throw LumaError.downloadFailed(songId: song.id,
                underlying: HTTPTransferFailure(response: response, stage: "audio download response"))
        }

        try await installDownloadedAudio(intent, tempURL: tempURL, response: response, identity: identity, transferKey: key)
        journal.remove(intent.id)
    }

    /// Normal completion and relaunch recovery share validation, encoding and metadata commit.
    func installDownloadedAudio(_ intent: BackgroundDownloadJournal.Record, tempURL: URL, response: URLResponse,
                                identity: ServerRequestIdentity? = nil, transferKey: MediaTransferKey? = nil) async throws {
        let song = intent.song
        let committedSongID = song.id
        let serverId = intent.serverID
        let requestedFormat = intent.format
        let albumCoverArtID = intent.albumCoverArtID
        let expectedOriginalSize = intent.expectedOriginalSize
        let originalContainer = intent.originalContainer
        let accountIsActive = await MainActor.run {
            serverService.state.activeServer?.id == serverId && !serverService.state.isSigningOut
                && (identity.map { serverService.state.requestIsCurrent($0) } ?? true)
        }
        guard accountIsActive else { throw CancellationError() }

        // Never save a poisoned payload as a permanent download (Subsonic error-as-200
        // envelope, empty or truncated body) — unlike the cache it is never evicted,
        // so a broken file would play as silence forever.
        do {
            try AudioResponseValidator.validate(fileAt: tempURL, response: response, songId: committedSongID, logger: Logger.download)
        } catch {
            throw LumaError.downloadFailed(songId: committedSongID, underlying: error)
        }

        if let expectedOriginalSize, expectedOriginalSize > 0 {
            let receivedSize = (try? FileManager.default.attributesOfItem(atPath: tempURL.path)[.size] as? Int64) ?? 0
            guard receivedSize == expectedOriginalSize else {
                struct OriginalSizeMismatch: Error & Sendable {
                    let expected: Int64
                    let received: Int64
                }
                throw LumaError.downloadFailed(
                    songId: song.id,
                    underlying: OriginalSizeMismatch(expected: expectedOriginalSize, received: receivedSize)
                )
            }
        }

        var payloadURL = tempURL
        var mimeType = response.mimeType ?? "audio/mpeg"
        var locallyEncodedAAC = false
        if requestedFormat == .aac128 || requestedFormat == .aac256 {
            do {
                let encoded = try await AACDownloadEncoder.prepare(fileAt: tempURL,
                    bitRate: (requestedFormat.subsonicMaxBitRate ?? 256) * 1_000)
                payloadURL = encoded.url
                locallyEncodedAAC = encoded.wasEncoded
                if encoded.wasEncoded { mimeType = "audio/mp4" }
            } catch {
                throw LumaError.downloadFailed(songId: committedSongID, underlying: error)
            }
        }
        defer { if payloadURL != tempURL { try? FileManager.default.removeItem(at: payloadURL) } }
        if Task.isCancelled { throw CancellationError() }
        let ext = requestedFormat.downloadFileExtension(
            mimeType: locallyEncodedAAC ? mimeType : response.mimeType,
            originalSuffix: song.suffix ?? originalContainer
        )
        let storedPath = "\(serverId.uuidString)/\(UUID().uuidString).\(ext)"
        let installedURL = downloadsDirectory.appendingPathComponent(storedPath)

        let unified = usesUnifiedAudio
        ManagedAudioStore.shared.acquire(installedURL)
        defer { ManagedAudioStore.shared.release(installedURL) }
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: installedURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fileManager.fileExists(atPath: installedURL.path) {
            try fileManager.removeItem(at: installedURL)
        }
        // Keep staged bytes until SwiftData commits, including across process termination.
        try LocalAudioFileStore.install(payloadURL, at: installedURL, sharesImmutableSource: true)
        var committed = false
        defer { if !committed { try? FileManager.default.removeItem(at: installedURL) } }

        // Faststart-remux non-faststart m4a for AudioStreaming offline playback.
        // Skip Atmos / multichannel — remux can strip spatial bitstreams; those use AVPlayer.
        let skipRemux: Bool = {
            let probe = DisplayableSong(from: song)
            return requestedFormat.subsonicMaxBitRate == nil && AudioQualityClassifier.requiresSystemPlayer(probe)
        }()
        var wasRemuxed = false
        if !skipRemux, case .remuxed = await AudioFaststartRemuxer().remuxToFaststartIfNeeded(at: installedURL) {
            wasRemuxed = true
            Logger.download.info("Faststart-remuxed m4a download '\(song.id, privacy: .public)'")
        } else if skipRemux {
            Logger.download.info("[SPATIAL] Skipping faststart remux for Dolby/multichannel '\(song.id, privacy: .public)'")
        }

        // `Song` is Sendable, so the main-actor commit below reads its fields directly.
        // Format details describe the stored file: a transcode keeps only its target bit rate.
        let storedMimeType = mimeType
        let mediaPath = song.path
        let musicBrainzID = song.musicBrainzId
        let isrc = song.isrc?.first
        let coverArtId = song.coverArt ?? albumCoverArtID
        let isTranscoded = requestedFormat.subsonicMaxBitRate != nil
        let bitRate = isTranscoded ? requestedFormat.subsonicMaxBitRate : song.bitRate
        let bitDepth = isTranscoded ? nil : song.bitDepth
        let samplingRate = isTranscoded ? nil : song.samplingRate
        let channelCount = isTranscoded ? nil : song.channelCount
        let explicitStatus = song.explicitStatus
        let storedSize = Self.diskByteCount(at: installedURL)
        let loudness = song.replayGain

        let savedTransferIdentity = !locallyEncodedAAC && !wasRemuxed ? try transferKey.map { try JSONEncoder().encode($0) } : nil

        // Commit audio before fetching optional artwork so slow covers cannot hide a finished track.
        let supersededPaths = try await MainActor.run {
            guard !Task.isCancelled, serverService.state.activeServer?.id == serverId,
                  !serverService.state.isSigningOut,
                  identity.map({ serverService.state.requestIsCurrent($0) }) ?? true else { throw CancellationError() }
            return try ManagedAudioStore.shared.withLock {
                let context = ModelContext(modelContainer)
                let stableID = mediaIdentityService?.observe(
                    remoteID: committedSongID,
                    serverId: serverId,
                    entityType: .song
                )
                let freshRecord = DownloadedTrack(
                    localStableID: stableID,
                    songId: committedSongID,
                    serverId: serverId,
                    albumId: song.albumId,
                    filePath: storedPath,
                    fileSize: storedSize,
                    mimeType: storedMimeType,
                    isOriginalAudio: !isTranscoded,
                    title: song.title,
                    artist: song.artist,
                    artistId: song.artistId,
                    album: song.album,
                    trackNumber: song.track,
                    discNumber: song.discNumber,
                    durationSeconds: song.duration,
                    mediaPath: mediaPath,
                    musicBrainzID: musicBrainzID,
                    isrc: isrc,
                    coverArtId: coverArtId,
                    suffix: ext,
                    genre: song.genres?.first?.name ?? song.genre,
                    bitRate: bitRate,
                    bitDepth: bitDepth,
                    samplingRate: samplingRate,
                    channelCount: channelCount,
                    comment: song.comment,
                    explicitStatus: explicitStatus,
                    replayGainTrackGain: loudness?.trackGain,
                    replayGainTrackPeak: loudness?.trackPeak,
                    replayGainAlbumGain: loudness?.albumGain,
                    replayGainAlbumPeak: loudness?.albumPeak,
                    replayGainBaseGain: loudness?.baseGain,
                    replayGainFallbackGain: loudness?.fallbackGain
                )
                let previous = try context.fetch(FetchDescriptor<DownloadedTrack>(predicate: #Predicate {
                    $0.songId == committedSongID && $0.serverId == serverId
                }))
                var supersededPaths = previous.map(\.filePath)
                if unified {
                    let existing = try context.fetch(FetchDescriptor<CachedTrack>(predicate: #Predicate {
                        $0.songId == committedSongID && $0.serverId == serverId
                    })).first
                    let asset = existing ?? CachedTrack(songId: committedSongID, serverId: serverId, filePath: storedPath,
                                                        fileSize: storedSize, mimeType: storedMimeType)
                    if let existing { supersededPaths.append(existing.filePath) } else { context.insert(asset) }
                    asset.filePath = storedPath
                    asset.fileSize = storedSize
                    asset.mimeType = storedMimeType
                    asset.isPinned = true
                    asset.transferIdentity = savedTransferIdentity
                }
                for old in previous { context.delete(old) }
                context.insert(freshRecord)
                do {
                    try context.save()
                } catch {
                    context.rollback()
                    try? FileManager.default.removeItem(at: installedURL)
                    Logger.download.error("DownloadService: track record save failed for '\(committedSongID, privacy: .public)' — \(error)")
                    throw error
                }
                return supersededPaths
            }
        }
        committed = true
        for path in supersededPaths where path != storedPath {
            removeUnreferencedAudio(path)
        }

        publish(progress: DownloadProgress(
            songId: committedSongID, serverId: serverId, progress: 1.0, totalBytes: storedSize, receivedBytes: storedSize
        ))
        Logger.download.info("Downloaded '\(committedSongID, privacy: .public)' (\(storedSize) bytes)")
    }

    // MARK: - Album download

    func recoverBackgroundDownloads() async {
        guard !recoveryInProgress else { return }
        recoveryInProgress = true
        defer { recoveryInProgress = false }
        let generation = downloadGeneration
        guard cancellationTask == nil else { return }
        guard let identity = await MainActor.run(body: {
            serverService.state.activeServer.flatMap { try? serverService.state.requestIdentity(for: $0.id) }
        }) else { return }
        await backgroundDownloads.observeRestoredAudio(serverID: identity.serverID, activity: activity)
        for record in journal.completed() where record.serverID == identity.serverID {
            guard downloadGenerationIsCurrent(generation) else { return }
            let key = downloadKey(songId: record.song.id, serverId: record.serverID)
            guard audioFlights[key] == nil else { continue }
            defer { activity.end(record.song.id, server: record.serverID, attempt: record.id) }
            do {
                let existing = await downloadedURL(forSongId: record.song.id, serverId: record.serverID,
                                                  requiresOriginal: record.format.subsonicMaxBitRate == nil)
                guard await MainActor.run(body: { serverService.state.requestIsCurrent(identity) }) else { return }
                try checkDownloadGeneration(generation)
                guard audioFlights[key] == nil, journal.contains(record.id) else { continue }
                if existing == nil {
                    let task = Task { try await self.installDownloadedAudio(record,
                        tempURL: self.journal.payloadURL(record.id), response: record.response, identity: identity) }
                    let flightID = UUID()
                    audioFlights[key] = Flight(id: flightID, task: task, consumers: [UUID()])
                    defer { if audioFlights[key]?.id == flightID { audioFlights[key] = nil } }
                    try await awaitOwnedDownload(task)
                }
                journal.remove(record.id)
            } catch {
                // A disk/database failure remains recoverable at the next foreground/launch.
                Logger.download.error("Restored download commit failed: \(error, privacy: .private)")
            }
        }
    }
}
