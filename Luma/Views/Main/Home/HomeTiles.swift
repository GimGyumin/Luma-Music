// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import OSLog
import SwiftData
import SwiftSonic
import SwiftUI

// MARK: - Shared tile layout

/// A square picture with a bold one-line title and an optional second line. Every Home shelf tile
/// uses it; the picture receives the side length the column gives it.
private struct HomeTileLayout<Picture: View>: View {
    let title: String
    var subtitle: String?
    let zoomSourceID: String
    let zoomNamespace: Namespace.ID
    @ViewBuilder let picture: (_ side: CGFloat) -> Picture

    var body: some View {
        VStack(alignment: .leading, spacing: LumaSpacing.xs) {
            GeometryReader { proxy in picture(proxy.size.width) }
                .aspectRatio(1, contentMode: .fit)
                .lumaMatchedTransitionSource(id: zoomSourceID, in: zoomNamespace)
            Text(title)
                .font(.lumaCaption)
                .fontWeight(.semibold)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let subtitle {
                Text(subtitle)
                    .font(.lumaCaption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

private struct HomeSquareCover: View {
    let id: String
    let side: CGFloat

    var body: some View {
        CoverArtView(id: id, size: Int(side * 2))
            .frame(width: side, height: side)
            .lumaCoverStyle(cornerRadius: LumaCornerRadius.standard)
    }
}

// MARK: - Pinned item

/// A pinned album, playlist, artist or song. Songs have no page of their own, so their tile plays.
struct HomePinTile: View {
    let pin: PinnedItem
    let zoomNamespace: Namespace.ID

    @Environment(\.appContainer) private var container
    @Environment(\.modelContext) private var dataContext

    private var kind: PinnedItemType { PinnedItemType(rawValue: pin.itemType) ?? .album }
    private var title: String { LocalizedTitles.shared.item(pin.itemId, pin.displayName) }
    private var coverID: String { pin.coverArtId ?? pin.itemId }

    var body: some View {
        Group {
            if let page {
                NavigationLink(value: page.albumZoom(sourceID: pin.itemId, namespace: zoomNamespace)) { tile }
            } else {
                Button(action: playSong) { tile }
                    .accessibilityHint(String(localized: "Play", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            }
        }
        .buttonStyle(.plain)
        .lazyCollectionContextMenu(
            itemType: kind, itemId: pin.itemId,
            displayName: pin.displayName, displaySubtitle: pin.displaySubtitle,
            coverArtId: pin.coverArtId, favoriteType: favoriteType
        ) {
            guard let container else { return [] }
            return try await PinnedSongsLoader(container: container, dataContext: dataContext).songs(for: pin)
        }
    }

    private var tile: some View {
        HomeTileLayout(title: title, zoomSourceID: pin.itemId, zoomNamespace: zoomNamespace) { side in
            switch kind {
            case .playlist:
                PlaylistCoverThumbnail(playlistId: pin.itemId, serverId: pin.serverId, coverArtId: coverID,
                                       title: title, size: side)
            case .artist:
                CoverArtView(id: coverID, size: Int(side * 2), placeholderSystemImage: "person.fill")
                    .frame(width: side, height: side)
                    .clipShape(Circle())
            case .album, .song:
                HomeSquareCover(id: coverID, side: side)
            }
        }
    }

    private var page: HomeDestination? {
        switch kind {
        case .album: .albumById(id: pin.itemId, name: pin.displayName, subtitle: pin.displaySubtitle, coverArtId: pin.coverArtId)
        case .playlist: .playlistById(id: pin.itemId, name: pin.displayName, coverArtId: pin.coverArtId)
        case .artist: .artistById(id: pin.itemId, name: pin.displayName, coverArtId: pin.coverArtId)
        case .song: nil
        }
    }

    /// Subsonic servers cannot star playlists.
    private var favoriteType: FavoriteType? {
        switch kind {
        case .album: .album
        case .song: .song
        case .artist: .artist
        case .playlist: nil
        }
    }

    private func playSong() {
        guard let container else { return }
        Task {
            do {
                let loader = PinnedSongsLoader(container: container, dataContext: dataContext)
                try await container.playerService.play(tracks: [await loader.song(for: pin, title: title)], startIndex: 0)
            } catch {
                Logger.player.error("[PLAYBACK] pinned song play failed: \(error.logSummary, privacy: .public)")
            }
        }
    }
}

// MARK: - Library link

/// One row of the library shortcuts: symbol, title, chevron.
struct LibraryLinkLabel: View {
    let title: String
    let symbol: String

    @ScaledMetric(relativeTo: .body) private var symbolSide: CGFloat = 28

    var body: some View {
        HStack(spacing: LumaSpacing.m) {
            Image(systemName: symbol)
                .font(.title3)
                .frame(width: symbolSide, height: symbolSide)
                .accessibilityHidden(true)
            Text(title).font(.body)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .foregroundStyle(.primary)
        .padding(.vertical, LumaSpacing.s)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

// MARK: - Recent download

nonisolated struct RecentDownload: Identifiable, Sendable {
    nonisolated enum Kind: Sendable {
        case album, playlist
    }
    let id: String
    let contentID: String
    let kind: Kind
    let name: String
    let byline: String
    let coverArtId: String?
    let savedAt: Date
    let serverId: UUID
}

struct HomeDownloadedItemCard: View {
    let download: RecentDownload
    let destination: HomeDestination
    let zoomNamespace: Namespace.ID

    @Environment(\.appContainer) private var container

    private var coverID: String { download.coverArtId ?? download.contentID }

    var body: some View {
        NavigationLink(value: destination.albumZoom(sourceID: download.id, namespace: zoomNamespace)) {
            HomeTileLayout(title: LocalizedTitles.shared.item(download.contentID, download.name),
                           subtitle: download.byline.isEmpty ? nil : download.byline,
                           zoomSourceID: download.id, zoomNamespace: zoomNamespace) { side in
                switch download.kind {
                case .playlist:
                    PlaylistCoverThumbnail(playlistId: download.contentID, serverId: download.serverId,
                                           coverArtId: coverID, title: download.name, size: side)
                case .album:
                    HomeSquareCover(id: coverID, side: side)
                }
            }
        }
        .buttonStyle(.plain)
        .lazyCollectionContextMenu(
            itemType: download.kind == .album ? .album : .playlist, itemId: download.contentID,
            displayName: download.name, displaySubtitle: download.byline,
            coverArtId: download.coverArtId, favoriteType: download.kind == .album ? .album : nil,
            songLoader: downloadedSongs
        )
    }

    /// Only the files on this device: the card stands for the download, not for the server's copy.
    private func downloadedSongs() async -> [DisplayableSong] {
        guard let container, download.serverId == container.serverState.activeServer?.id else { return [] }
        let downloads = container.downloadService
        let songs = switch download.kind {
        case .album: await downloads.localAlbumData(albumId: download.contentID, serverId: download.serverId)?.songs
        case .playlist: await downloads.localPlaylistData(playlistId: download.contentID, serverId: download.serverId)?.songs
        }
        return songs ?? []
    }
}

// MARK: - Recently added album

struct RecentAlbumTile: View {
    let album: AlbumID3
    let sourceID: String
    let zoomNamespace: Namespace.ID

    @Environment(\.appContainer) private var container

    var body: some View {
        HomeTileLayout(title: album.shownName, subtitle: album.shownArtist,
                       zoomSourceID: sourceID, zoomNamespace: zoomNamespace) { side in
            HomeSquareCover(id: album.coverArt ?? album.id, side: side)
        }
        .lazyCollectionContextMenu(
            itemType: .album, itemId: album.id,
            displayName: album.name, displaySubtitle: album.artist ?? "",
            coverArtId: album.coverArt, favoriteType: .album
        ) {
            let detail = try await container?.libraryService.album(id: album.id)
            return (detail?.song ?? []).map { DisplayableSong(from: $0) }
        }
    }
}
