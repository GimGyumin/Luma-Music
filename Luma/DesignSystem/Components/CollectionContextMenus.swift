// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic
import OSLog
import UIKit

/// Long-press menu for a collection whose tracks are already loaded. Play actions only appear
/// when `songs` is non-empty; the edit/delete entries only when their handlers are supplied.
struct CollectionContextMenuModifier: ViewModifier {
    let itemType: PinnedItemType
    let itemId, displayName, displaySubtitle: String
    let coverArtId: String?
    let coverImage: PlatformImage?
    let songs: [DisplayableSong]
    let favoriteType: FavoriteType?
    let onEdit, onDelete: (() -> Void)?

    @Environment(\.appContainer) private var container
    @State private var isPinLimitAlertPresented = false

    private var subject: CollectionMenuSubject {
        CollectionMenuSubject(kind: itemType, id: itemId, title: displayName,
                              subtitle: displaySubtitle, artworkID: coverArtId)
    }

    func body(content: Content) -> some View {
        content
            .musicShareDraggable(itemID: itemId, title: displayName)
            .contextMenu {
                Group {
                    ContextMenuShareAction(itemID: itemId, text: displayName)

                    if !songs.isEmpty {
                        playbackSection
                    }

                    InstantMixMenuButton(container: container, subject: subject)

                    Divider()

                    HomePinMenuButton(pin: subject.homePin, limitAlertShown: $isPinLimitAlertPresented)

                    if let favoriteType {
                        favoriteSection(for: favoriteType)
                    }

                    playlistManagementSection
                }
                .tint(.primary)
                .foregroundStyle(.primary)
            } preview: {
                subject.preview(image: coverImage, container: container)
            }
            .homePinLimitAlert(isPresented: $isPinLimitAlertPresented)
    }

    /// Play, shuffle and the two queue placements, followed by a separator.
    @ViewBuilder
    private var playbackSection: some View {
        Button {
            let tracks = songs
            Task { await playCollection(tracks, using: container) }
        } label: {
            Label("Play", systemImage: "play.fill")
        }

        Button {
            // Shuffle once at tap time so the order is fixed before playback starts.
            let shuffledOrder = songs.shuffled()
            Task { await playCollection(shuffledOrder, using: container) }
        } label: {
            Label("Shuffle", systemImage: "shuffle")
        }

        Button {
            let tracks = songs
            Task { await container?.playerService.playNext(tracks) }
        } label: {
            PlayNextAfterCurrentLabel()
        }

        Button {
            let tracks = songs
            Task { await container?.playerService.addToQueue(tracks) }
        } label: {
            DestinationMenuLabel.addToQueue()
        }

        Divider()
    }

    @ViewBuilder
    private func favoriteSection(for type: FavoriteType) -> some View {
        Divider()

        Button {
            toggleCollectionFavorite(type, itemId: itemId, in: container)
        } label: {
            FavoriteMembershipReader(itemType: type, itemId: itemId) { starred in
                Label(
                    starred ? "Remove from Favorites" : "Add to Favorites",
                    systemImage: starred ? "star.slash" : "star"
                )
            }
        }
    }

    /// Playlist-only entries; nothing (not even the separator) when no handler was passed.
    @ViewBuilder
    private var playlistManagementSection: some View {
        let hasManagementActions = onEdit != nil || onDelete != nil
        if hasManagementActions {
            Divider()
        }

        if let editPlaylist = onEdit {
            Button(action: editPlaylist) { Label("Edit Playlist", systemImage: "pencil") }
        }

        if let deletePlaylist = onDelete {
            Button(role: .destructive, action: deletePlaylist) { Label("Delete Playlist", systemImage: "trash") }
        }
    }
}

// MARK: - Lazy collection context menu (albums without pre-loaded songs)

/// Same menu family as `CollectionContextMenuModifier`, but the tracks are only requested from
/// `songLoader` once an action that needs them is chosen (for example Recently Added on Home).
struct LazyCollectionContextMenuModifier: ViewModifier {
    let itemType: PinnedItemType
    let itemId, displayName, displaySubtitle: String
    let coverArtId: String?
    let coverImage: PlatformImage?
    let favoriteType: FavoriteType?
    let songLoader: () async throws -> [DisplayableSong]

    @Environment(\.appContainer) private var container
    @Environment(ArtworkImageCache.self) private var artworkImageCache
    @State private var isPinLimitAlertPresented = false
    /// The tracks waiting for a playlist. The sheet is driven by this value itself, so what it shows can never
    /// lag behind whether it is showing.
    @State private var playlistRequest: AddToPlaylistRequest?

    private var subject: CollectionMenuSubject {
        CollectionMenuSubject(kind: itemType, id: itemId, title: displayName,
                              subtitle: displaySubtitle, artworkID: coverArtId)
    }

    private var isAlbum: Bool { itemType == .album }

    private var isDownloadable: Bool {
        isAlbum || itemType == .playlist
    }

    private var isServerOnline: Bool { container?.serverState.isOnline == true }

    func body(content: Content) -> some View {
        content
            .musicShareDraggable(itemID: itemId, title: displayName)
            .contextMenu {
                Group {
                    quickActions

                    Divider()

                    Button {
                        Task {
                            guard let tracks = await loadSongs() else { return }
                            await playCollection(tracks, using: container)
                        }
                    } label: {
                        Label("Play", systemImage: "play.fill")
                    }

                    Button {
                        Task {
                            guard let tracks = await loadSongs() else { return }
                            await playCollection(tracks.shuffled(), using: container)
                        }
                    } label: {
                        Label("Shuffle", systemImage: "shuffle")
                    }

                    InstantMixMenuButton(container: container, subject: subject)

                    Divider()

                    HomePinMenuButton(pin: subject.homePin, limitAlertShown: $isPinLimitAlertPresented)

                    if isAlbum {
                        albumNavigationSection
                    }

                    Divider()

                    Button {
                        Task {
                            guard let tracks = await loadSongs() else { return }
                            await container?.playerService.playNext(tracks)
                        }
                    } label: {
                        PlayNextAfterCurrentLabel()
                    }

                    Button {
                        Task {
                            guard let tracks = await loadSongs() else { return }
                            await container?.playerService.addToQueue(tracks)
                        }
                    } label: {
                        DestinationMenuLabel.addToQueue()
                    }
                }
                .tint(.primary)
                .foregroundStyle(.primary)
            } preview: {
                subject.preview(
                    image: coverImage ?? artworkImageCache.cachedImage(for: subject.previewArtworkID, tier: .thumb),
                    container: container
                )
            }
            .homePinLimitAlert(isPresented: $isPinLimitAlertPresented)
            .sheet(item: $playlistRequest) { request in
                AddToPlaylistSheet(songs: request.songs)
            }
            // Pin and favorite state come from the shared `LibraryMembershipStore` through leaf
            // views in the menu: no per-cell SwiftData lookup as cells scroll in. The preview reads
            // the visible cell's cached thumbnail when the menu opens.
    }

    /// The compact row at the top of the menu: download, favorite and share.
    private var quickActions: some View {
        ControlGroup {
            if isDownloadable {
                Button(action: downloadCollection) {
                    Label("Download", systemImage: "arrow.down.circle")
                }
                .disabled(!isServerOnline)
            }

            if let favoriteType {
                Button {
                    toggleCollectionFavorite(favoriteType, itemId: itemId, in: container)
                } label: {
                    FavoriteMembershipReader(itemType: favoriteType, itemId: itemId) { starred in
                        Label(
                            starred ? "Unfavorite" : "Favorite",
                            systemImage: starred ? "star.fill" : "star"
                        )
                    }
                }
            }

            ContextMenuShareAction(itemID: itemId, text: shareText)
        }
    }

    /// Album-only entries: jump to the album's artist, or add the whole album to a playlist.
    @ViewBuilder
    private var albumNavigationSection: some View {
        Button {
            Task {
                guard let firstTrack = await loadSongs()?.first else { return }
                postNavigateToArtist(track: firstTrack)
            }
        } label: {
            DestinationMenuLabel(
                title: String(localized: "Go to Artist", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                subtitle: displaySubtitle.isEmpty ? nil : LocalizedTitles.shared.artist(displaySubtitle),
                systemImage: "music.mic")
        }

        Button {
            Task {
                guard let tracks = await loadSongs() else { return }
                playlistRequest = AddToPlaylistRequest(songs: tracks)
            }
        } label: {
            DestinationMenuLabel.addToPlaylist(systemImage: "text.badge.plus")
        }
    }

    /// The loader's tracks, or nil when loading threw or produced an empty list.
    private func loadSongs() async -> [DisplayableSong]? {
        guard let loaded = try? await songLoader(), !loaded.isEmpty else { return nil }
        return loaded
    }

    private func downloadCollection() {
        guard let container, let serverID = container.serverState.activeServer?.id else { return }
        Task {
            do {
                try await startDownload(in: container, serverID: serverID)
            } catch {
                // A cancelled request is the user's own doing and gets no error toast.
                guard !UserFacingError.isCancellation(error) else { return }
                container.toastService.showError(UserFacingError.downloadFailed.displayMessage)
            }
        }
    }

    private func startDownload(in container: AppContainer, serverID: UUID) async throws {
        guard isAlbum else {
            let playlistDetail = try await container.libraryService.playlist(id: itemId)
            try await container.downloadService.download(playlist: playlistDetail, serverId: serverID)
            return
        }
        let albumDetail = try await container.libraryService.album(id: itemId)
        try await container.downloadService.download(album: albumDetail, serverId: serverID)
    }

    private var shareText: String {
        guard !displaySubtitle.isEmpty else { return displayName }
        return "\(displayName) — \(displaySubtitle)"
    }
}

// MARK: - Shared menu pieces

/// What both collection menus know about the item they are attached to.
private struct CollectionMenuSubject {
    let kind: PinnedItemType
    let id: String
    let title: String
    let subtitle: String
    let artworkID: String?

    var homePin: HomePin {
        HomePin(kind: kind, id: id, title: title, subtitle: subtitle, coverID: artworkID)
    }

    /// Artwork the preview falls back to: the item's own id when it has no cover art id.
    var previewArtworkID: String { artworkID ?? id }

    @MainActor
    func preview(image: PlatformImage?, container: AppContainer?) -> some View {
        CollectionContextPreview(
            coverImage: image,
            coverArtID: previewArtworkID,
            displayName: LocalizedTitles.shared.item(id, title),
            displaySubtitle: LocalizedTitles.shared.artist(subtitle),
            isArtist: kind == .artist
        )
        .lumaPreviewEnvironment(container)
    }
}

/// "Instant Mix" entry, seeded from the menu's item.
private struct InstantMixMenuButton: View {
    let container: AppContainer?
    let subject: CollectionMenuSubject

    var body: some View {
        Button {
            playInstantMix(container: container, itemID: subject.id, source: subject.kind.instantMixSource)
        } label: {
            Label("Instant Mix", systemImage: "wand.and.stars")
        }
    }
}

/// Starts `tracks` from the first one. Failures are logged only, never shown.
@MainActor
private func playCollection(_ tracks: [DisplayableSong], using container: AppContainer?) async {
    do {
        try await container?.playerService.play(tracks: tracks, startIndex: 0)
    } catch {
        Logger.player.error("[PLAYBACK] play failed: \(error.logSummary, privacy: .public)")
    }
}

/// Flips the item's favorite state as it is right now.
@MainActor
private func toggleCollectionFavorite(_ type: FavoriteType, itemId: String, in container: AppContainer?) {
    // The service updates the shared store as soon as it writes (and rolls it back on
    // failure), so the label follows without a local snapshot.
    let wasFavorite = container?.libraryMembership.isFavorite(type, itemId: itemId) == true
    Task {
        if wasFavorite {
            try? await container?.favoritesService.unstar(itemType: type, itemId: itemId)
        } else {
            try? await container?.favoritesService.star(itemType: type, itemId: itemId)
        }
    }
}

private extension PinnedItemType {
    /// The Instant Mix seed kind that matches this pinned item kind.
    var instantMixSource: JellyfinInstantMixSource {
        switch self {
        case .song: .song
        case .album: .album
        case .artist: .artist
        case .playlist: .playlist
        }
    }
}

// MARK: - Menu leaves

/// "Play Next" label that reads the current title itself, so the row or cell that owns the menu
/// does not observe track changes.
struct PlayNextAfterCurrentLabel: View {
    @Environment(\.appContainer) private var container

    var body: some View {
        DestinationMenuLabel.playNext(after: container?.playerState.currentTrack?.shownTitle)
    }
}

/// Reads one item's favorite state from the shared `LibraryMembershipStore`. Only this leaf
/// observes the store, so a star change re-renders the label, not the row around it.
struct FavoriteMembershipReader<Content: View>: View {
    let itemType: FavoriteType
    let itemId: String
    @ViewBuilder let content: (_ isFavorite: Bool) -> Content

    @Environment(\.appContainer) private var container

    var body: some View {
        content(container?.libraryMembership.isFavorite(itemType, itemId: itemId) == true)
    }
}

/// Reads one item's pin state from the shared `LibraryMembershipStore`; see
/// `FavoriteMembershipReader`.
struct PinMembershipReader<Content: View>: View {
    let itemType: PinnedItemType
    let itemId: String
    @ViewBuilder let content: (_ isPinned: Bool) -> Content

    @Environment(\.appContainer) private var container

    var body: some View {
        content(container?.libraryMembership.isPinned(itemType, itemId: itemId) == true)
    }
}

@MainActor
func playInstantMix(container: AppContainer?, itemID: String, source: JellyfinInstantMixSource) {
    guard let container else { return }
    Task {
        do {
            let songs = try await container.jellyfinService.instantMix(
                canonicalItemID: itemID,
                source: source
            )
            guard !songs.isEmpty else {
                container.toastService.showError("Instant Mix returned no tracks.")
                return
            }
            try await container.playerService.play(tracks: songs, startIndex: 0)
        } catch {
            Logger.player.error("Instant Mix failed: \(error.logSummary, privacy: .public)")
            container.toastService.showError("Instant Mix isn’t available on this server.")
        }
    }
}

// MARK: - View extensions

/// One "Add to Playlist" request: the tracks to add, with an identity so each request gets its own sheet.
private struct AddToPlaylistRequest: Identifiable {
    let id = UUID()
    let songs: [DisplayableSong]
}
