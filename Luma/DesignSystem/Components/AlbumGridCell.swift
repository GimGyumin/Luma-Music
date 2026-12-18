// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftSonic
import SwiftUI

/// An album in an adaptive grid (Albums, Recently Added, Search discovery). The cover fills the
/// column width, so the requested artwork size follows the layout.
struct AlbumGridCell: View {
    let album: AlbumID3
    var zoomSourceId: String? = nil
    var zoomNamespace: Namespace.ID? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: LumaSpacing.s) {
            cover
            caption
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .albumLongPressMenu(album)
    }

    private var cover: some View {
        GeometryReader { proxy in
            let side = max(proxy.size.width, 1)
            CoverArtView(id: album.coverArt ?? album.id, size: Int(side * 2))
                .frame(width: side, height: side)
                .lumaCoverStyle(cornerRadius: LumaCornerRadius.standard)
        }
        .aspectRatio(1, contentMode: .fit)
        .lumaMatchedTransitionSource(id: zoomSourceId, in: zoomNamespace)
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(album.shownName).libraryRowTitle()
            if let artist = album.shownArtist {
                Text(artist).font(.lumaCaption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}
