// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import Foundation

/// Which songs of a list can play while the server cannot be used.
nonisolated enum OfflinePlaybackPolicy {
    /// The queue to play and where it starts.
    ///
    /// - `onDevice`: ids with a copy on this device, or nil when the server can stream.
    /// - `startIndex`: the tapped song, or nil for a Play button, which then starts
    ///   with the first song that can play.
    ///
    /// A tapped song without a copy keeps the list as it is: playing it fails, and the
    /// listener is told why instead of hearing a different song.
    static func queue(_ songs: [DisplayableSong], startIndex: Int?,
                      onDevice: Set<String>?) -> (songs: [DisplayableSong], startIndex: Int) {
        let start = startIndex ?? 0
        guard let onDevice, songs.indices.contains(start) else { return (songs, start) }
        func canPlay(_ song: DisplayableSong) -> Bool { song.isDownloaded || onDevice.contains(song.id) }
        if startIndex != nil, !canPlay(songs[start]) { return (songs, start) }
        let playable = songs.filter(canPlay)
        guard !playable.isEmpty else { return (songs, start) }
        let skipped = startIndex == nil ? 0 : songs[..<start].count { !canPlay($0) }
        return (playable, startIndex == nil ? 0 : start - skipped)
    }
}
