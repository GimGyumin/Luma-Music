// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import AppIntents
import SwiftUI

/// An album in a flat list (search results, favorites, compact library layout): cover, name, artist, year.
struct AlbumRow: View {
    let albumId: String
    let name: String
    let artist: String?
    let year: Int?
    let coverArtId: String?
    /// Defaults to the album id. Pass another id when the same album can appear twice on one page.
    var zoomSourceId: String? = nil
    var zoomNamespace: Namespace.ID? = nil

    @Environment(\.appContainer) private var container

    var body: some View {
        LibraryRowLayout {
            CoverArtCard(id: coverArtId ?? albumId, size: 56)
                .lumaMatchedTransitionSource(id: zoomSourceId ?? albumId, in: zoomNamespace)
        } lines: {
            Text(name).libraryRowTitle()
            if let artist {
                Text(artist).font(.lumaCellSubtitle).foregroundStyle(.secondary).lineLimit(1)
            }
            if let year {
                // A year is a label, not a quantity: no grouping separator.
                Text(verbatim: String(year)).font(.lumaCaption).foregroundStyle(.tertiary)
            }
        }
        .albumLongPressMenu(id: albumId, name: name, artist: artist, coverArtId: coverArtId)
        .appEntityIdentifier(onscreenEntity)
    }

    /// Lets Siri resolve "this album" to the row on screen.
    private var onscreenEntity: EntityIdentifier? {
        guard #available(iOS 27.0, *) else { return nil }
        let serverId = container?.serverState.activeServer?.id
        return OnscreenEntityAnnotation.albumIdentifier(id: albumId, title: name, artist: artist, serverId: serverId)
    }
}
