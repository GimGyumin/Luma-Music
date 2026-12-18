// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftData
import SwiftSonic
import OSLog

/// Fetches and caches structured lyrics for the active server, with optional LRCLIB fallback.
///
/// All persistence uses a private ModelContext created per operation.
/// No UIKit or SwiftUI imports — this actor is platform-agnostic.

extension LyricsService {
    func generateLibraryLyrics(
        library: any LibraryServiceProtocol,
        serverId: UUID,
        mode: LibraryGenerationMode = .appCache
    ) -> AsyncThrowingStream<LibraryLyricsEvent, Error> {
        let (stream, continuation) = AsyncThrowingStream<LibraryLyricsEvent, Error>.makeStream()

        let task = Task {
            do {
                if mode == .serverFiles {
                    guard await MainActor.run(body: { self.serverService.state.activeServer?.id }) == serverId else {
                        throw CancellationError()
                    }
                }
                let generationClient = mode == .serverFiles
                    ? try await self.serverService.makeLyricsGenerationClient() : nil
                let songs = try await self.allLibrarySongs(library: library)
                if mode == .appCache { Self.reserveLibraryLyricsCapacity(for: songs.count) }
                let preference = LyricsSourcePreference.current()
                var tally = LibraryLyricsProgress(total: songs.count)

                for track in songs {
                    if Task.isCancelled { throw CancellationError() }
                    if mode == .serverFiles {
                        guard await MainActor.run(body: { self.serverService.state.activeServer?.id }) == serverId else {
                            throw CancellationError()
                        }
                    }
                    tally.processed += 1

                    let verdict: LibraryLyricsEvent.Outcome
                    if mode == .appCache,
                       let cached = await self.cachedLyrics(songId: track.id, serverId: serverId),
                       Self.shouldSkipLibraryCache(cached.list, preference: preference) {
                        tally.skipped += 1
                        verdict = .skipped
                    } else {
                        let match = LyricsMatchInfo(song: DisplayableSong(from: track))
                        do {
                            let list: LyricsList
                            if let generationClient {
                                // One enhanced request per track. Never substitute local or external
                                // lyrics: only a server request can trigger nd-lyrics file writing.
                                list = try await generationClient.getLyricsBySongId(id: track.id, enhanced: true)
                                if Task.isCancelled { throw CancellationError() }
                                guard await MainActor.run(body: { self.serverService.state.activeServer?.id }) == serverId else {
                                    throw CancellationError()
                                }
                                guard !list.structuredLyrics.isEmpty else { throw LyricsError.notFound }
                            } else {
                                list = try await self.fetchLyrics(
                                    forSongId: track.id, serverId: serverId, match: match, policy: .libraryGeneration
                                )
                            }
                            tally.found += 1
                            verdict = .found(Self.kind(of: list))
                        } catch is CancellationError {
                            throw CancellationError()
                        } catch {
                            if Task.isCancelled { throw CancellationError() }
                            if mode == .serverFiles, !(error is LyricsError && (error as? LyricsError) == .notFound) {
                                tally.failed += 1
                                verdict = .failed(error.localizedDescription)
                            } else {
                                tally.missing += 1
                                verdict = .missing
                            }
                            Logger.lyrics.debug(
                                "Library lyrics generation missed \(track.title, privacy: .private): \(error.logSummary, privacy: .public)"
                            )
                        }
                    }

                    let event = LibraryLyricsEvent(songTitle: track.title, artist: track.artist, outcome: verdict, progress: tally)
                    continuation.yield(event)
                }

                continuation.finish()
            } catch is CancellationError {
                continuation.finish(throwing: CancellationError())
            } catch {
                continuation.finish(throwing: error)
            }
        }

        continuation.onTermination = { _ in
            task.cancel()
        }

        return stream
    }

    nonisolated static func shouldSkipLibraryCache(_ list: LyricsList, preference: LyricsSourcePreference) -> Bool {
        preference == .external ? Self.hasSynced(list) : Self.hasKaraoke(list)
    }

    nonisolated static func kind(of list: LyricsList) -> LyricKind {
        if list.structuredLyrics.contains(where: \.hasKaraokeCues) {
            return .karaoke
        }
        if list.structuredLyrics.contains(where: { $0.synced && !$0.line.isEmpty }) {
            return .synced
        }
        return .unsynced
    }

    func allLibrarySongs(library: any LibraryServiceProtocol) async throws -> [Song] {
        let batchSize = 500
        var collected: [Song] = []
        var cursor = 0
        while true {
            let page = try await library.librarySongs(offset: cursor, count: batchSize)
            collected.append(contentsOf: page)
            // A short (or empty) page means the library has been read to the end.
            if page.count < batchSize { break }
            cursor += batchSize
        }
        return collected
    }
}
