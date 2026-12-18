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
    func supportsSongLyricsV2() async -> Bool? {
        guard let caps = try? await serverService.makeSwiftSonicClient().loadCapabilities() else {
            return nil
        }
        return caps.supports(.songLyrics, version: 2)
    }

    func fetchRawTTML(songId: String, serverId: UUID) async -> Data? {
        if let cached = await cachedLyrics(songId: songId, serverId: serverId),
           let rawTTML = cached.rawTTML {
            return rawTTML
        }

        let rawTTML = await fetchRawTTMLFromServer(songId: songId)
        if let rawTTML,
           let cached = await cachedLyrics(songId: songId, serverId: serverId) {
            await persistLyrics(
                cached.list,
                songId: songId,
                serverId: serverId,
                fetchedWithEnhanced: cached.fetchedWithEnhanced,
                rawTTML: rawTTML
            )
        }
        return rawTTML
    }

    func fetchRawTTMLFromServer(songId: String) async -> Data? {
        do {
            let activeServerID = await MainActor.run { serverService.state.activeServer?.id }
            let resolvedSongID = if let activeServerID {
                await MainActor.run {
                    mediaIdentityService?.resolveCurrentID(songId, serverId: activeServerID, entityType: .song) ?? songId
                }
            } else {
                songId
            }
            let sonic = try await serverService.makeSwiftSonicClient()
            // Re-use the client's own properly authed URL and just swap the endpoint path.
            guard let streamRequest = sonic.coverArtURL(id: resolvedSongID) else { return nil }
            // Extract the base and auth from the coverArt URL, swap path/params.
            var comps = URLComponents(url: streamRequest, resolvingAgainstBaseURL: false)
            if let path = comps?.path {
                comps?.path = (path as NSString).deletingLastPathComponent + "/getLyricsBySongId.view"
            }
            var items = comps?.queryItems ?? []
            items.removeAll { $0.name == "id" || $0.name == "size" || $0.name == "enhanced" }
            items.append(URLQueryItem(name: "id", value: resolvedSongID))
            items.append(URLQueryItem(name: "enhanced", value: "true"))
            comps?.queryItems = items
            guard let requestURL = comps?.url else { return nil }
            var request = URLRequest(url: requestURL)
            request.timeoutInterval = 15
            if let credentials = try? await serverService.activeCredentials() {
                for (headerName, headerValue) in credentials.customHeaders {
                    request.setValue(headerValue, forHTTPHeaderField: headerName)
                }
            }
            let (body, reply) = try await rawLyricsSession.data(for: request)
            let status = (reply as? HTTPURLResponse)?.statusCode ?? 0
            return (200..<300).contains(status) ? body : nil
        } catch {
            Logger.lyrics.debug("Raw TTML fetch skipped: \(error.logSummary, privacy: .public)")
            return nil
        }
    }

    func fetchEmbedded(songId requestedID: String, serverId: UUID) async throws -> LyricsList {
        let resolvedSongID = await MainActor.run {
            mediaIdentityService?.resolveCurrentID(requestedID, serverId: serverId, entityType: .song) ?? requestedID
        }
        var claimsSupport = true
        do {
            let sonic = try await serverService.makeSwiftSonicClient()
            // Probe capabilities, but don't trust a failed/cancelled extension list —
            // a cancelled getOpenSubsonicExtensions leaves songLyrics=false even when
            // the server supports lyrics (seen after credential reentry / task cancellation).
            let capabilities = try? await sonic.loadCapabilities()
            claimsSupport = capabilities?.supports(.songLyrics) ?? true
            // Navidrome 0.63+ advertises songLyrics [1,2] — request karaoke / kind / agents.
            // When the probe fails, still request enhanced so we don't permanently cache LRC-only.
            let enhanced = capabilities?.supports(.songLyrics, version: 2) ?? true
            let fetched = try await sonic.getLyricsBySongId(id: resolvedSongID, enhanced: enhanced)
            if fetched.structuredLyrics.isEmpty { throw LyricsError.notFound }
            // Also try to fetch raw TTML for embedded translations.
            let rawData = await fetchRawTTMLFromServer(songId: resolvedSongID)
            if Task.isCancelled { throw CancellationError() }
            await persistLyrics(fetched, songId: resolvedSongID, serverId: serverId, fetchedWithEnhanced: enhanced, rawTTML: rawData)
            return fetched
        } catch let lyricsFailure as LyricsError {
            throw lyricsFailure
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if Task.isCancelled || PlaybackFailure.classify(error).kind == .cancelled {
                throw CancellationError()
            }
            // Only surface "unsupported" when the capability probe was conclusive.
            guard claimsSupport || !Self.looksLikeUnsupportedEndpoint(error) else {
                throw LyricsError.notSupportedByServer
            }
            if let fallback = await cachedLyrics(songId: requestedID, serverId: serverId) {
                Logger.lyrics.info("Network error, returning cached lyrics — songId=\(requestedID, privacy: .public)")
                return fallback.list
            }
            Logger.lyrics.error("Lyrics fetch failed — songId=\(requestedID, privacy: .public): \(error.logSummary, privacy: .public)")
            let reason = error.localizedDescription
            throw LyricsError.networkError(underlying: reason)
        }
    }

    static func looksLikeUnsupportedEndpoint(_ error: Error) -> Bool {
        let text = error.localizedDescription.lowercased()
        return text.contains("not implemented")
            || text.contains("not supported")
            || text.contains("unknown method")
            || text.contains("404")
    }
}
