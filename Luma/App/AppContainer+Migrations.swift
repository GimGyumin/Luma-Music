// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import OSLog
import SwiftData

// MARK: - Listening history migration

extension AppContainer {
    private nonisolated static let listeningEventsMigratedKey = "luma.listeningEventsMigrated.v1"

    /// One-time copy of the old `PlaybackEvent` rows from the main store into the CloudKit-backed
    /// listening store. Rows whose id already exists in the listening store are not copied again.
    nonisolated static func migratePlaybackEventsIfNeeded(
        from main: ModelContainer, to listening: ModelContainer, defaults: UserDefaults = .standard,
        fetch: (ModelContext) throws -> [PlaybackEvent] = { try $0.fetch(FetchDescriptor<PlaybackEvent>()) }
    ) {
        guard !defaults.bool(forKey: listeningEventsMigratedKey) else { return }

        let legacyStore = ModelContext(main)
        let cloudStore = ModelContext(listening)
        let pending: [PlaybackEvent]
        let alreadyCopied: Set<UUID>
        do {
            pending = try fetch(legacyStore)
            alreadyCopied = Set(try fetch(cloudStore).map(\.id))
        } catch {
            // Not being able to read is different from having nothing to copy: keep the flag clear
            // so the next launch tries again.
            Logger.stats.error("Playback migration read failed: \(error.logSummary, privacy: .public)")
            return
        }
        guard !pending.isEmpty else {
            defaults.set(true, forKey: listeningEventsMigratedKey)
            return
        }

        let fresh = pending.filter { !alreadyCopied.contains($0.id) }
        for legacy in fresh {
            cloudStore.insert(cloudCopy(of: legacy))
        }

        do {
            try cloudStore.save()
        } catch {
            Logger.stats.error("Failed to migrate playback events: \(error.logSummary, privacy: .public)")
            return
        }
        defaults.set(true, forKey: listeningEventsMigratedKey)
        Logger.stats.info("Migrated \(fresh.count, privacy: .public) playback events into CloudKit listening store")
    }

    /// A new, unsaved event carrying every field of `legacy`, including its id.
    private nonisolated static func cloudCopy(of legacy: PlaybackEvent) -> PlaybackEvent {
        PlaybackEvent(
            id: legacy.id,
            trackId: legacy.trackId,
            trackTitle: legacy.trackTitle,
            albumId: legacy.albumId,
            albumTitle: legacy.albumTitle,
            artistId: legacy.artistId,
            artistName: legacy.artistName,
            genre: legacy.genre,
            timestamp: legacy.timestamp,
            durationListened: legacy.durationListened,
            trackDuration: legacy.trackDuration,
            wasCompleted: legacy.wasCompleted,
            serverId: legacy.serverId
        )
    }
}

// MARK: - Cover art cache invalidation

extension AppContainer {
    private static let coverArtCacheVersionKey = "luma.coverArtCacheVersion"
    private static let currentCoverArtCacheVersion = 5

    /// Drops resized cover derivatives once after the decode format changes. Original covers,
    /// offline artwork and completion records do not depend on the thumbnail pipeline and stay.
    static func invalidateCoverArtCacheIfNeeded(
        artworkCache: ArtworkImageCache, coverArtsDirectory: URL? = nil,
        defaults: UserDefaults = .standard
    ) {
        let previousVersion = defaults.integer(forKey: coverArtCacheVersionKey)
        guard previousVersion < currentCoverArtCacheVersion else { return }
        artworkCache.clearCache()
        deleteResizedCovers(in: coverArtsDirectory ?? standardCoverArtsFolder)
        URLCache.shared.removeAllCachedResponses()
        defaults.set(currentCoverArtCacheVersion, forKey: coverArtCacheVersionKey)
        Logger.player.info("ArtworkImageCache: invalidated resized derivatives (version \(previousVersion) → \(currentCoverArtCacheVersion)); original covers retained")
    }

    private static var standardCoverArtsFolder: URL {
        migrationDocumentsFolder.appendingPathComponent("app.luma/coverarts")
    }

    /// Removes the `@thumb` and `@hero` renditions in `folder`; every other file is kept.
    private static func deleteResizedCovers(in folder: URL) {
        let manager = FileManager.default
        let listing = (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let renditions = listing.filter { file in
            let name = file.lastPathComponent
            return name.hasSuffix("@thumb") || name.hasSuffix("@hero")
        }
        for rendition in renditions {
            try? manager.removeItem(at: rendition)
        }
    }
}

// MARK: - Legacy cover art sweep

extension AppContainer {
    private static let artworkLegacySweepKey = "luma.artworkLegacySweep_v2"

    /// Formerly deleted untagged cover files (bare `{id}` names without `@thumb` or `@hero`) left
    /// by builds that predate artwork tiers.
    ///
    /// Those were full-resolution JPEGs of several megabytes; decoding one at thumbnail size took
    /// around a second off the main thread and starved audio decoding, which crackled while a queue
    /// loaded. The image cache no longer reads them, so deleting them only reclaimed space. Now the
    /// sweep just records itself as done: an untagged file may be the only offline copy of a cover,
    /// so originals and legacy downloads are kept.
    static func sweepLegacyCoverArtFiles() {
        UserDefaults.standard.set(true, forKey: Self.artworkLegacySweepKey)
    }
}

// MARK: - Audio extension migration

extension AppContainer {
    private static let audioExtMigrationKey = "luma.audioExtMigration_v1"

    /// One-time repair of downloads saved with a `.mpeg` extension.
    ///
    /// Early downloads took their extension from the HTTP Content-Type, so `audio/mpeg` became
    /// `.mpeg`. AVPlayer reads that as a video type (public.mpeg) rather than public.mp3, and MP3s
    /// silently failed to play.
    ///
    /// Steps, in order:
    /// 1. Empty the ephemeral audio cache, whose entries may all use `.mpeg`.
    /// 2. Rename each downloaded `.mpeg` file using the server's `suffix` saved on the
    ///    DownloadedTrack, or a MIME-type lookup when there is no suffix.
    /// 3. Point the SwiftData records of every renamed file at its new path.
    static func migrateAudioExtensionsIfNeeded(
        modelContainer: ModelContainer,
        cacheService: any CacheServiceProtocol
    ) async {
        guard !UserDefaults.standard.bool(forKey: audioExtMigrationKey) else { return }

        await cacheService.clearAll()
        Logger.migration.info("[ExtMigration] Ephemeral audio cache cleared")

        let audioFolder = downloadedAudioFolder
        let context = ModelContext(modelContainer)
        let downloads = (try? context.fetch(FetchDescriptor<DownloadedTrack>())) ?? []

        var renamed = 0
        var skipped = 0
        for track in downloads {
            guard let repairedPath = correctedAudioPath(for: track) else { continue }
            let previousPath = track.filePath
            let source = audioFolder.appendingPathComponent(previousPath)
            let destination = audioFolder.appendingPathComponent(repairedPath)

            guard FileManager.default.fileExists(atPath: source.path) else {
                Logger.migration.warning("[ExtMigration] File missing, skipping: '\(previousPath, privacy: .public)'")
                skipped += 1
                continue
            }
            do {
                try moveFile(at: source, replacing: destination)
                track.filePath = repairedPath
                for copy in cachedCopies(of: track, storedAt: previousPath, in: context) {
                    copy.filePath = repairedPath
                }
                renamed += 1
                Logger.migration.info("[ExtMigration] '\(previousPath, privacy: .public)' → '\(repairedPath, privacy: .public)'")
            } catch {
                Logger.migration.error("[ExtMigration] Rename failed '\(previousPath, privacy: .public)': \(error.logSummary, privacy: .public)")
                skipped += 1
            }
        }

        try? context.save()
        UserDefaults.standard.set(true, forKey: audioExtMigrationKey)
        Logger.migration.info("[ExtMigration] Complete: \(renamed) renamed, \(skipped) skipped")
    }

    // v3: v2 was spent on fresh installs, where it ran over an empty download set, called that a
    // clean pass and set its done flag, so the scan-and-remux path never actually ran. Bumping the
    // version runs it again; the attempt counter's key moves with it so the count starts over.
    private static let m4aFaststartMigrationKey = "luma.m4aFaststartMigration_v3"
    private static let m4aFaststartAttemptsKey = "luma.m4aFaststartMigration_v3_attempts"
    private static let m4aFaststartMaxAttempts = 3

    /// Rewrites already-downloaded m4a files into faststart order so AudioStreaming, which cannot
    /// open non-faststart M4A, can play them offline. Started at launch without being awaited.
    ///
    /// Safe to retry: the done flag is set only after a clean pass, meaning the save succeeded and
    /// no remux failed. Files that failed (a transient export error at launch, say) are tried
    /// again on later launches, at most `m4aFaststartMaxAttempts` passes in total, so a file that
    /// can never be fixed does not cause a retry on every launch forever.
    ///
    /// Files are recognised by their bytes (`ftyp`), not their extension, which also catches an
    /// m4a that the extension repair above renamed to `.mp3`. Because a remux changes the bytes,
    /// `DownloadedTrack.fileSize` is refreshed from the new file, falling back to 0 like the
    /// download path does, so `downloadedURL`'s `fileSize == 0` escape covers a failed size read
    /// rather than storing a stale size. Only DownloadedTrack is scanned; CachedTrack is phase 2.
    static func migrateM4AFaststartIfNeeded(modelContainer: ModelContainer) async {
        guard !UserDefaults.standard.bool(forKey: m4aFaststartMigrationKey) else { return }

        let audioFolder = downloadedAudioFolder
        let context = ModelContext(modelContainer)
        let downloads = (try? context.fetch(FetchDescriptor<DownloadedTrack>())) ?? []
        let remuxer = AudioFaststartRemuxer()

        var remuxed = 0
        var failed = 0
        var containers = 0
        for track in downloads {
            let fileURL = audioFolder.appendingPathComponent(track.filePath)
            // Judge the container by content so a wrong or renamed extension does not hide it.
            guard FileManager.default.fileExists(atPath: fileURL.path),
                  AudioFaststartRemuxer.isM4AContainer(atPath: fileURL.path) else { continue }
            containers += 1
            ManagedAudioStore.shared.acquire(fileURL)
            defer { ManagedAudioStore.shared.release(fileURL) }
            let outcome = await remuxer.remuxToFaststartIfNeeded(at: fileURL)
            switch outcome {
            case .remuxed:
                // New bytes, new size. A failed read stores 0, which downloadedURL tolerates.
                let refreshedSize = FileStat.read(fileURL)?.size ?? 0
                track.fileSize = refreshedSize
                for copy in cachedCopies(of: track, storedAt: track.filePath, in: context) {
                    copy.fileSize = refreshedSize
                    copy.transferIdentity = nil
                }
                remuxed += 1
                Logger.migration.info("[M4AFaststart] faststart-remuxed '\(track.songId, privacy: .public)'")
            case .failed:
                failed += 1
                Logger.migration.warning("[M4AFaststart] export failed '\(track.songId, privacy: .public)' — will retry next boot")
            case .skipped:
                break   // already faststart, or not an MP4 container after all
            }
        }

        // Persist the size changes. Only a clean pass is marked done, so failures get retried.
        let saved: Bool
        do {
            try context.save()
            saved = true
        } catch {
            saved = false
            Logger.migration.error("[M4AFaststart] save failed: \(error.logSummary, privacy: .public) — not marking done, will retry")
        }

        let attempt = UserDefaults.standard.integer(forKey: m4aFaststartAttemptsKey) + 1
        UserDefaults.standard.set(attempt, forKey: m4aFaststartAttemptsKey)
        let outOfAttempts = attempt >= m4aFaststartMaxAttempts
        if saved, failed == 0 || outOfAttempts {
            UserDefaults.standard.set(true, forKey: m4aFaststartMigrationKey)
            if failed > 0 {
                Logger.migration.warning("[M4AFaststart] giving up after \(attempt) attempts with \(failed) still failing")
            }
        }
        Logger.migration.info("[M4AFaststart] Complete: \(remuxed) remuxed, \(failed) failed of \(containers) m4a (\(downloads.count) total), attempt \(attempt)")
    }

    // MARK: Shared helpers

    private static var migrationDocumentsFolder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private static var downloadedAudioFolder: URL {
        migrationDocumentsFolder.appendingPathComponent("app.luma/audio", isDirectory: true)
    }

    /// The path a `.mpeg` download should be renamed to, or nil when the track is not affected or
    /// no better extension is known.
    private static func correctedAudioPath(for track: DownloadedTrack) -> String? {
        let legacyExtension = ".mpeg"
        guard track.filePath.hasSuffix(legacyExtension) else { return nil }
        let declared = track.suffix ?? ""
        let replacement = declared.isEmpty ? fileExtension(forMimeType: track.mimeType) : declared
        guard replacement != "mpeg" else { return nil }
        return String(track.filePath.dropLast(legacyExtension.count)) + ".\(replacement)"
    }

    /// Moves `source` to `destination`, deleting whatever already occupies the destination.
    private static func moveFile(at source: URL, replacing destination: URL) throws {
        let manager = FileManager.default
        if manager.fileExists(atPath: destination.path) {
            try manager.removeItem(at: destination)
        }
        try manager.moveItem(at: source, to: destination)
    }

    /// Cache records of the same song and server that reference the file at `path`.
    private static func cachedCopies(
        of track: DownloadedTrack, storedAt path: String, in context: ModelContext
    ) -> [CachedTrack] {
        let songID = track.songId
        let serverID = track.serverId
        let sameSong = FetchDescriptor<CachedTrack>(predicate: #Predicate {
            $0.songId == songID && $0.serverId == serverID
        })
        let records = (try? context.fetch(sameSong)) ?? []
        return records.filter { $0.filePath == path }
    }

    private static let extensionsByMimeType: [String: String] = [
        "audio/mpeg": "mp3", "audio/mp3": "mp3",
        "audio/flac": "flac", "audio/x-flac": "flac",
        "audio/aac": "aac", "audio/x-aac": "aac", "audio/aacp": "aac",
        "audio/mp4": "m4a", "audio/m4a": "m4a", "audio/x-m4a": "m4a",
        "audio/ogg": "ogg",
        "audio/opus": "opus",
        "audio/wav": "wav", "audio/x-wav": "wav",
        "audio/aiff": "aiff", "audio/x-aiff": "aiff",
        "audio/eac3": "ec3", "audio/ec3": "ec3", "audio/ac3": "ec3",
    ]

    /// Extension for a MIME type, matched case-insensitively; `mpeg` when the type is unknown.
    private static func fileExtension(forMimeType mimeType: String) -> String {
        extensionsByMimeType[mimeType.lowercased()] ?? "mpeg"
    }
}
