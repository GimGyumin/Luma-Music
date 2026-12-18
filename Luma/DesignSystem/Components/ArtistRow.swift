// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import AppIntents
import SwiftSonic
import SwiftUI

/// An artist in a flat list: round portrait, name and album count. Many servers have no artist
/// images, so the person symbol is a normal sight here, not an error state.
struct ArtistRow: View {
    let artist: ArtistID3

    @Environment(\.appContainer) private var container

    private static let portraitSide: CGFloat = 44

    var body: some View {
        LibraryRowLayout {
            CoverArtView(id: artist.coverArt ?? artist.id, size: Int(Self.portraitSide * 2),
                         placeholderSystemImage: "person.fill")
                .frame(width: Self.portraitSide, height: Self.portraitSide)
                .clipShape(Circle())
        } lines: {
            Text(artist.shownName).libraryRowTitle()
            if let albumCount = artist.albumCount {
                Text(LumaCountLabel.albums(albumCount)).font(.lumaCaption).foregroundStyle(.secondary)
            }
        }
        .appEntityIdentifier(onscreenEntity)
    }

    /// Lets Siri resolve "this artist" to the row on screen.
    private var onscreenEntity: EntityIdentifier? {
        guard #available(iOS 27.0, *) else { return nil }
        let serverId = container?.serverState.activeServer?.id
        return OnscreenEntityAnnotation.artistIdentifier(id: artist.id, name: artist.name, serverId: serverId)
    }
}
