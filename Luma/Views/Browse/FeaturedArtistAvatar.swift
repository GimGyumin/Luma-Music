// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic

/// Circular picture for one entry of a playlist's "Featured Artists" row.
///
/// The cover of one of the artist's tracks is visible immediately. Meanwhile the view looks the artist up in
/// `LibraryService`'s shared name index (`findArtist(byName:)`, built once from `getArtists`, so there is no
/// request per artist) and, when that artist has a picture of its own, preloads it through
/// `artworkImageCache`. The circle switches only after the picture is in memory, and CoverArtView keeps the
/// previous image until the new one resolves, so nothing flashes. If the lookup fails (offline, a different
/// spelling, an id that doesn't match) or the artist has no picture, the track cover simply stays.
struct FeaturedArtistAvatar: View {
    let artist: FeaturedArtist
    var size: CGFloat = 76

    @Environment(\.appContainer) private var container
    @State private var artistPhotoId: String?

    /// Track cover shown until, or instead of, the artist's own picture.
    private var trackCoverId: String { artist.coverArtId ?? artist.id }

    var body: some View {
        CoverArtView(id: artistPhotoId ?? trackCoverId, size: 160, placeholderSystemImage: "music.mic")
            .frame(width: size, height: size)
            .clipShape(Circle())
            .task(id: artist.id) { await upgradeToArtistPhoto() }
    }

    /// Replaces the track cover with the artist's picture once that picture is known to load.
    private func upgradeToArtistPhoto() async {
        guard artistPhotoId == nil, let container,
              let photoId = await verifiedPhotoId(using: container) else { return }
        // Load first: an artist whose picture can't be fetched keeps the track cover instead of a blank circle.
        if await container.artworkImageCache.load(coverArtId: photoId, tier: .thumb) != nil {
            artistPhotoId = photoId
        }
    }

    /// The indexed artist's picture id, or `nil` when the match is not this artist or would show the same image.
    private func verifiedPhotoId(using container: AppContainer) async -> String? {
        guard let indexed = await container.libraryService.findArtist(byName: artist.name) else { return nil }
        // Two artists can share a name; only trust the hit when it is the artist this cell navigates to.
        guard indexed.id == artist.id, let photoId = indexed.coverArt, photoId != trackCoverId else { return nil }
        return photoId
    }
}
