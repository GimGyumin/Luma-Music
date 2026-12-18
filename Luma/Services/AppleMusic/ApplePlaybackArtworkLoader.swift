// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic

extension AppleAlbumMatch {
    nonisolated init?(album: AlbumID3) {
        let credits = (album.artists ?? []).map(\.name).joined(separator: " & ")
        let artist = [album.displayArtist, credits, album.artist].compactMap { $0 }
            .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? ""
        let codes = Self.normalizedRecordingCodes((album.song ?? []).flatMap { $0.isrc ?? [] })
        guard !artist.isEmpty || !codes.isEmpty else { return nil }
        self.init(title: album.name, artist: artist, edition: album.version,
                  year: album.releaseDate?.year ?? album.year, originalYear: album.originalReleaseDate?.year,
                  trackCount: album.songCount > 0 ? album.songCount : nil, musicBrainzID: album.musicBrainzId,
                  recordingCodes: codes)
    }
}

@MainActor
struct ApplePlaybackArtworkLoader {
    nonisolated struct Key: Hashable, Sendable {
        let serverID: UUID
        let accountRevision: UInt64
        let albumID: String
        let forceImmersive: Bool
    }

    let libraryService: any LibraryServiceProtocol
    let libraryIndex: LibraryIndexService
    let serverState: ServerState

    func key(for albumID: String?, forceImmersive: Bool = ImmersiveArtworkSettings.isForced()) -> Key? {
        guard AppleArtworkNetworkAccess.isEnabled, let albumID, !albumID.isEmpty,
              let serverID = serverState.activeServer?.id,
              let identity = try? serverState.requestIdentity(for: serverID) else { return nil }
        return .init(serverID: serverID, accountRevision: identity.revision, albumID: albumID,
                     forceImmersive: forceImmersive)
    }

    func load(_ request: Key, includeSquareMotion: Bool = false) async -> (image: LoadedAppleArtwork?, catalog: MotionArtworkCatalogID?) {
        guard !Task.isCancelled, key(for: request.albumID) == request else { return (nil, nil) }
        let indexAlbum = libraryIndex.searchableSnapshot?.albumCatalog?.first { $0.id == request.albumID }
        let album: AlbumID3?
        if let indexAlbum, AppleAlbumMatch(album: indexAlbum) != nil {
            album = indexAlbum
        } else if serverState.canUseServer {
            album = try? await libraryService.album(id: request.albumID)
        } else {
            album = nil
        }
        guard !Task.isCancelled, key(for: request.albumID) == request else { return (nil, nil) }
        let match = album.flatMap(AppleAlbumMatch.init(album:))

        let allowNetwork = serverState.isOnline && !serverState.isNetworkConstrained
        let scale: CGFloat = serverState.usesCellularQuality ? 1.5 : 3
        let identity = "\(request.serverID.uuidString)|\(request.albumID)"
        var order = AppleArtworkKind.albumHeroOrder(force: request.forceImmersive)
        if includeSquareMotion, !order.contains(.albumSquare) { order.append(.albumSquare) }
        let provider = AppleMusicArtworkProvider.albums
        var artwork = await provider.loadPlaybackAlbumArtwork(match: match, localIdentity: identity, order: order,
            displayWidth: 420, scale: scale, allowNetwork: allowNetwork)
        // The lightweight library index often omits track tags. Fetch them only after a catalog miss.
        if artwork.catalog == nil, indexAlbum != nil, match?.recordingCodes.isEmpty == true,
           allowNetwork, serverState.canUseServer, !Task.isCancelled, key(for: request.albumID) == request,
           let detail = try? await libraryService.album(id: request.albumID),
           let detailedMatch = AppleAlbumMatch(album: detail), !detailedMatch.recordingCodes.isEmpty,
           !Task.isCancelled, key(for: request.albumID) == request {
            artwork = await provider.loadPlaybackAlbumArtwork(match: detailedMatch, localIdentity: identity, order: order,
                displayWidth: 420, scale: scale, allowNetwork: allowNetwork)
        }
        guard !Task.isCancelled, key(for: request.albumID) == request else { return (nil, nil) }
        return artwork
    }
}
