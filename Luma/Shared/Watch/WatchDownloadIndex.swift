// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// A song of a collection saved on the watch.
nonisolated struct WatchSavedSong: Codable, Hashable, Sendable {
    /// `index` is the song's row in the collection.
    var track: WatchTrack
    var album: String?
    var artworkID: String?
    var fileName: String
}

/// A playlist or album the watch keeps for listening without a network.
nonisolated struct WatchSavedCollection: Codable, Hashable, Sendable {
    var collection: WatchCollection
    var title: String
    var artworkID: String?
    /// Added by the watch from what was played lately, and removed again when it ages out.
    var isAutomatic: Bool
    /// Empty until the song list has arrived.
    var songs: [WatchSavedSong] = []
    /// The account it was saved under.
    var library: String? = nil
}

/// What is saved on the watch. The files themselves are the record of what has arrived.
///
/// Compiled into both targets; only the watch uses it, and the iPhone's test bundle covers it.
nonisolated struct WatchDownloadIndex: Codable, Equatable, Sendable {
    private(set) var collections: [WatchSavedCollection] = []
    /// The account whose music is shown. Ids repeat between servers, so nothing crosses over.
    private(set) var library: String?

    var visible: [WatchSavedCollection] { collections.filter { $0.library == library } }

    subscript(collection: WatchCollection) -> WatchSavedCollection? {
        visible.first { $0.collection == collection }
    }

    mutating func use(_ library: String) {
        // What was saved before the account was known belongs to the first one learnt.
        if self.library == nil {
            for row in collections.indices where collections[row].library == nil {
                collections[row].library = library
            }
        }
        self.library = library
    }

    private func row(of collection: WatchCollection) -> Int? {
        collections.firstIndex { $0.collection == collection && $0.library == library }
    }

    /// Adds or replaces. A collection the person chose stays chosen when it is added again
    /// automatically.
    mutating func save(_ saved: WatchSavedCollection) {
        var saved = saved
        saved.library = library
        guard let row = row(of: saved.collection) else {
            collections.append(saved)
            return
        }
        saved.isAutomatic = saved.isAutomatic && collections[row].isAutomatic
        if saved.songs.isEmpty { saved.songs = collections[row].songs }
        collections[row] = saved
    }

    /// Returns the files the old list held that no collection needs any more.
    @discardableResult
    mutating func setSongs(_ songs: [WatchSavedSong], of collection: WatchCollection) -> Set<String> {
        guard let row = row(of: collection) else { return [] }
        let old = Set(collections[row].songs.map(\.fileName))
        collections[row].songs = songs
        return old.subtracting(fileNames)
    }

    /// The most a saved song takes: originals are kept up to 320 kbps, the rest arrives smaller.
    static func estimatedBytes(duration: TimeInterval) -> Int {
        // Four minutes stands in for a server that reports no length.
        Int(duration > 0 ? duration : 240) * 40_000
    }

    /// How many of the waiting songs, in order, fit in `room` bytes.
    static func count(fitting durations: [TimeInterval], in room: Int) -> Int {
        var room = room
        return durations.prefix { duration in
            room -= estimatedBytes(duration: duration)
            return room >= 0
        }.count
    }

    /// Returns the files no other collection still needs.
    @discardableResult
    mutating func remove(_ collection: WatchCollection) -> Set<String> {
        guard let row = row(of: collection) else { return [] }
        let removed = collections.remove(at: row)
        return Set(removed.songs.map(\.fileName)).subtracting(fileNames)
    }

    var fileNames: Set<String> {
        Set(collections.flatMap(\.songs).map(\.fileName))
    }

    /// The saved file of a song, under whichever collection brought it.
    func fileName(ofTrack trackID: String) -> String? {
        visible.lazy.flatMap(\.songs).first { $0.track.trackID == trackID }?.fileName
    }

    /// Automatic collections that are no longer among what was played lately.
    func expired(keeping recent: [WatchCollection]) -> [WatchCollection] {
        visible.filter { $0.isAutomatic && !recent.contains($0.collection) }.map(\.collection)
    }

    /// The songs that have arrived, in play order. A seed mixes the whole list the same way
    /// the iPhone does, so a row keeps its number when playback is handed back.
    static func playable(_ songs: [WatchSavedSong], shuffleSeed: UInt64?,
                         hasFile: (String) -> Bool) -> [WatchSavedSong] {
        var ordered = songs
        if let shuffleSeed {
            var generator = WatchShuffleGenerator(state: shuffleSeed)
            ordered = songs.shuffled(using: &generator).enumerated().map { index, song in
                var song = song
                song.track.index = index
                return song
            }
        }
        return ordered.filter { hasFile($0.fileName) }
    }

    /// A name that is safe on disk whatever the server's ids look like.
    static func fileName(trackID: String, fileExtension: String, library: String? = nil) -> String {
        let safe = Data(trackID.utf8).base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
        let clean = fileExtension.filter { $0.isLetter || $0.isNumber }
        let prefix = library.map { $0.isEmpty ? "" : "\($0)-" } ?? ""
        return "\(prefix)\(safe).\(clean.isEmpty ? "mp3" : clean)"
    }
}
