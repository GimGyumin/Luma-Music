// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// Stable value identities keep rows and navigation intact as another page arrives.
nonisolated enum SearchResultItem: Identifiable, Sendable {
    case song(DisplayableSong)
    case artist(LibraryIndexService.IndexedArtist)
    case album(LibraryIndexService.IndexedAlbum)
    case playlist(LibraryIndexService.IndexedPlaylist)

    var id: String {
        switch self {
        case .song(let value): "song:\(value.id)"
        case .artist(let value): "artist:\(value.id)"
        case .album(let value): "album:\(value.id)"
        case .playlist(let value): "playlist:\(value.id)"
        }
    }
    var title: String {
        switch self {
        case .song(let value): LocalizedTitleIndex.song(value.id, value.title)
        case .artist(let value): LocalizedTitleIndex.artist(value.name)
        case .album(let value): LocalizedTitleIndex.album(value.id, value.name)
        case .playlist(let value): value.name
        }
    }
    var coverArtId: String {
        switch self {
        case .song(let value): value.effectiveCoverArtId
        case .artist(let value): value.coverArtId ?? value.id
        case .album(let value): value.coverArtId ?? value.id
        case .playlist(let value): value.coverArtId ?? value.id
        }
    }
    @MainActor var subtitle: String {
        let kind: String
        let artist: String?
        switch self {
        case .song(let value):
            kind = String(localized: "Song", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
            artist = value.artist
        case .artist:
            kind = String(localized: "Artist", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
            artist = nil
        case .album(let value):
            kind = String(localized: "Album", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
            artist = value.artist
        case .playlist:
            kind = String(localized: "Playlist", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
            artist = nil
        }
        return [kind, artist.map { LocalizedTitles.shared.artist($0) }].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var candidate: LibrarySearchRanking.Candidate {
        switch self {
        case .song(let s):
            return .init(id: id, kind: .song, title: s.title, artist: s.artist ?? "", album: s.albumName ?? "",
                         details: s.librarySearchDetails, albumID: s.albumId,
                         signals: .init(plays: s.libraryPlayCount ?? 0, lastPlayed: s.libraryLastPlayed,
                                        favorite: s.libraryStarred != nil),
                         alternateTitle: LocalizedTitleIndex.translatedSong(s.id, s.title),
                         alternateArtist: LocalizedTitleIndex.translatedArtist(s.artist))
        case .artist(let value):
            return .init(id: id, kind: .artist, title: value.name,
                         alternateTitle: LocalizedTitleIndex.translatedArtist(value.name))
        case .album(let value):
            return .init(id: id, kind: .album, title: value.name, artist: value.artist ?? "",
                         details: value.relatedArtistNames.joined(separator: " "),
                         alternateTitle: LocalizedTitleIndex.translatedAlbum(value.id, value.name),
                         alternateArtist: LocalizedTitleIndex.translatedArtist(value.artist))
        case .playlist(let value): return .init(id: id, kind: .playlist, title: value.name)
        }
    }

    static func ranked(_ items: [Self], query: String, locale: Locale) -> [Self] {
        let index = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return LibrarySearchRanking.rank(items.map(\.candidate), query: query).top.compactMap { index[$0.id] }
    }

}

struct SearchResultLabel: View {
    let item: SearchResultItem
    var zoomSourceID: String? = nil
    var zoomNamespace: Namespace.ID? = nil

    var body: some View {
        HStack(spacing: 14) {
            CoverArtCard(id: item.coverArtId, size: 60, cornerRadius: isArtist ? 30 : 5)
                .lumaMatchedTransitionSource(id: zoomSourceID, in: zoomNamespace)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).font(.title3).lineLimit(1)
                Text(item.subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }

    private var isArtist: Bool {
        if case .artist = item { return true }
        return false
    }
}
