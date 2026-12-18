// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import Foundation

/// How a playlist page orders its songs. A view preference: the playlist on the
/// server keeps its own order, so "Playlist Order" can always be restored.
/// Choosing the selected order again reverses it.
nonisolated struct PlaylistSongSort: Equatable, Sendable {
    enum Field: String, CaseIterable, Sendable {
        case playlistOrder, title, artist, album, releaseDate
    }

    var field: Field = .playlistOrder
    var reversed = false

    var isPlaylistOrder: Bool { field == .playlistOrder && !reversed }

    /// The sort after the listener picks `chosen` from the menu.
    func choosing(_ chosen: Field) -> PlaylistSongSort {
        PlaylistSongSort(field: chosen, reversed: chosen == field && !reversed)
    }

    func apply(to songs: [DisplayableSong]) -> [DisplayableSong] {
        guard !isPlaylistOrder else { return songs }
        func text(_ a: String?, _ b: String?) -> ComparisonResult {
            (a ?? "").localizedStandardCompare(b ?? "")
        }
        func number(_ a: Int?, _ b: Int?) -> ComparisonResult {
            // A missing value sorts last.
            let a = a ?? .max, b = b ?? .max
            return a == b ? .orderedSame : (a < b ? .orderedAscending : .orderedDescending)
        }
        func albumName(_ song: DisplayableSong) -> String? {
            song.albumName.map { LocalizedTitleIndex.album(song.albumId, $0) }
        }
        func albumPosition(_ a: DisplayableSong, _ b: DisplayableSong) -> [ComparisonResult] {
            [text(albumName(a), albumName(b)), number(a.discNumber, b.discNumber), number(a.trackNumber, b.trackNumber)]
        }
        let sorted: [DisplayableSong]
        if field == .playlistOrder {
            sorted = songs
        } else {
            // Equal keys keep their playlist order.
            sorted = songs.enumerated().sorted { lhs, rhs in
                let a = lhs.element, b = rhs.element
                let keys: [ComparisonResult] = switch field {
                case .title: [text(LocalizedTitleIndex.song(a.id, a.title), LocalizedTitleIndex.song(b.id, b.title))]
                case .artist: [text(a.artist.map(LocalizedTitleIndex.artist), b.artist.map(LocalizedTitleIndex.artist))] + albumPosition(a, b)
                case .album: albumPosition(a, b)
                case .releaseDate: [number(a.year, b.year)] + albumPosition(a, b)
                case .playlistOrder: []
                }
                if let first = keys.first(where: { $0 != .orderedSame }) { return first == .orderedAscending }
                return lhs.offset < rhs.offset
            }.map(\.element)
        }
        return reversed ? sorted.reversed() : sorted
    }

    // MARK: Persistence (per playlist)

    private static func key(_ playlistID: String) -> String { "luma.playlist.sort.\(playlistID)" }

    static func load(playlistID: String, defaults: UserDefaults = .standard) -> PlaylistSongSort {
        let parts = (defaults.string(forKey: key(playlistID)) ?? "").split(separator: ":")
        guard parts.count == 2, let field = Field(rawValue: String(parts[0])) else { return PlaylistSongSort() }
        return PlaylistSongSort(field: field, reversed: parts[1] == "1")
    }

    func save(playlistID: String, defaults: UserDefaults = .standard) {
        if isPlaylistOrder { defaults.removeObject(forKey: Self.key(playlistID)) }
        else { defaults.set("\(field.rawValue):\(reversed ? 1 : 0)", forKey: Self.key(playlistID)) }
    }
}

/// The page asks for the ordered songs from several places on each update; sort
/// once per change of songs or order.
@MainActor
final class PlaylistSortCache {
    private var source: [DisplayableSong] = []
    private var sort = PlaylistSongSort()
    private var result: [DisplayableSong] = []

    func songs(_ songs: [DisplayableSong], sortedBy sort: PlaylistSongSort) -> [DisplayableSong] {
        guard !sort.isPlaylistOrder else { return songs }
        if sort != self.sort || songs != source {
            source = songs
            self.sort = sort
            result = sort.apply(to: songs)
        }
        return result
    }
}
