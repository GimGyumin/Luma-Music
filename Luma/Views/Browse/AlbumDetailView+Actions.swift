// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

extension AlbumDetailContentView {
    var albumDisplayName: String {
        guard let loaded = viewModel?.albumName, !loaded.isEmpty else { return initialName }
        return loaded
    }

    // MARK: - More menu

    var albumMoreMenu: some View {
        let songs = displaySongs()
        return Menu {
            ControlGroup {
                Button { songToAddToPlaylist = songs.first } label: {
                    DestinationMenuLabel.addToPlaylist(systemImage: "plus")
                }
                .disabled(songs.isEmpty || !isOnline)

                Button {
                    container?.toggleFavorite(.album, id: albumId, isFavorite: isAlbumFavorite)
                } label: {
                    Label(isAlbumFavorite
                          ? String(localized: "Remove from Favorites", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                          : String(localized: "Add to Favorites", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                          systemImage: isAlbumFavorite ? "star.fill" : "star")
                }
                .disabled(container?.serverState.activeServer == nil)
            }

            HomePinMenuButton(
                pin: HomePin(kind: .album, id: albumId, title: albumDisplayName,
                             subtitle: viewModel?.artistName ?? "", coverID: albumCoverId),
                limitAlertShown: $showPinLimitAlert
            )

            Divider()

            if !usesDesktopDetail {
                artworkPicker
                Divider()
            }

            Button { playInstantMix(container: container, itemID: albumId, source: .album) } label: {
                Label(String(localized: "Instant Mix", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), systemImage: "wand.and.stars")
            }
            .disabled(!isOnline)

            Button { Task { await container?.playerService.playNext(songs) } } label: {
                DestinationMenuLabel.playNext(after: container?.playerState.currentTrack?.shownTitle)
            }
            .disabled(songs.isEmpty)

            Button { Task { await container?.playerService.addToQueue(songs) } } label: {
                DestinationMenuLabel.addToQueue(systemImage: "text.line.last.and.arrowtriangle.forward")
            }
            .disabled(songs.isEmpty)

            if mode == .full, let vm = viewModel, !vm.isOffline {
                Divider()
                CollectionDownloadMenuButton(
                    songs: vm.songs, isDownloading: vm.isDownloadingAlbum, removeSymbol: "trash",
                    downloadAll: { await vm.downloadAlbum() },
                    downloadMissing: { await vm.downloadMissingTracks() },
                    cancel: { await vm.cancelAlbumDownload() },
                    remove: { showDeleteAlert = true }
                )
                WatchDownloadMenuButton(order: WatchDownloadOrder(
                    collection: .album(id: albumId), title: albumDisplayName, artworkID: albumCoverId))
            }
        } label: {
            Image(systemName: "ellipsis")
                .lumaArtworkToolbarGlyph(ink: navigationInk)
        }
        .menuOrder(.fixed)
        .lumaLegacyArtworkToolbarButtonStyle()
        .accessibilityLabel(String(localized: "More options", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
    }

    private var artworkPicker: some View {
        Picker("Album Artwork", selection: Binding(get: { artworkPreference }, set: setArtworkPreference)) {
            Text("Automatic").tag(AlbumArtworkPreference.automatic)
            Text("Full-Width Artwork").tag(AlbumArtworkPreference.fullBleed)
                .disabled(artworkAnalysis?.isOpaque != true)
            Text("Cover Card").tag(AlbumArtworkPreference.card)
        }
    }
}
