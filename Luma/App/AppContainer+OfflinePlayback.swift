// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import Foundation
import SwiftData

/// Playing from pages that list songs the device may not have.
extension AppContainer {
    /// Ids among `songs` with a downloaded or cached file. Nil while the server can stream,
    /// because every song can then play.
    private func onDeviceSongIDs(among songs: [DisplayableSong]) -> Set<String>? {
        guard !serverState.canUseServer, let serverID = serverState.activeServer?.id else { return nil }
        let ids = songs.map(\.id)
        let context = modelContainer.mainContext
        let downloaded = (try? context.fetch(FetchDescriptor<DownloadedTrack>(
            predicate: #Predicate { $0.serverId == serverID && ids.contains($0.songId) }))) ?? []
        let cached = (try? context.fetch(FetchDescriptor<CachedTrack>(
            predicate: #Predicate { $0.serverId == serverID && ids.contains($0.songId) }))) ?? []
        return Set(downloaded.map(\.songId)).union(cached.map(\.songId))
    }

    /// Whether this song has no way to play right now: the server cannot be used and the
    /// device holds no copy. Rows dim such songs.
    func isUnplayable(_ song: DisplayableSong) -> Bool {
        guard !song.isDownloaded, let onDevice = onDeviceSongIDs(among: [song]) else { return false }
        return !onDevice.contains(song.id)
    }

    /// Plays a page's songs. Offline, songs without a copy on the device are left out, so a
    /// queue does not stop at each of them.
    func playAvailable(_ songs: [DisplayableSong], startIndex: Int? = nil) async throws {
        let queue = OfflinePlaybackPolicy.queue(songs, startIndex: startIndex,
                                                onDevice: onDeviceSongIDs(among: songs))
        try await playerService.play(tracks: queue.songs, startIndex: queue.startIndex)
    }
}
