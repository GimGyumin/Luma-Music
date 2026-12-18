// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

extension PlaylistDetailView {
    // MARK: - Toolbar

    @ToolbarContentBuilder
    var toolbarContent: some ToolbarContent {
        // A failed page keeps only the back button.
        if playlistLoadFailure == nil {
            if generatedSource != nil {
                ToolbarItem(placement: .primaryAction) { generatedMixMenu }
            } else {
                // Music groups Share with More in one capsule over the cover.
                ToolbarItem(placement: .primaryAction) {
                    shareButton(style: .circle(foreground: headerTextColor))
                        .disabled(viewModel == nil || !isOnline)
                }
                ToolbarItem(placement: .primaryAction) { playlistMoreMenu }
            }
        }
    }

    private var isOnline: Bool { container?.serverState.isOnline == true }

    private var displayedName: String {
        guard let loaded = viewModel?.name, !loaded.isEmpty else { return initialName }
        return loaded
    }

    private var playlistShareText: String {
        "\(displayedName) · \(LumaCountLabel.songs(resolvedSongs(viewModel).count))"
    }

    // MARK: - Menus

    /// A mix lives on this device: it can be refreshed, not edited, pinned or deleted.
    private var generatedMixMenu: some View {
        Menu {
            downloadMenuButton
            Button { Task { await viewModel?.load(forceRefresh: true) } } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            ShareLink(item: playlistShareText)
            queueButtons(orderedSongs(viewModel))
        } label: {
            moreGlyph
        }
        .accessibilityLabel("More options")
    }

    private var playlistMoreMenu: some View {
        let songs = orderedSongs(viewModel)
        return Menu {
            ControlGroup {
                downloadMenuButton
                shareButton()
            }
            Section {
                HomePinMenuButton(
                    pin: HomePin(kind: .playlist, id: playlistId, title: displayedName,
                                 subtitle: LumaCountLabel.songs(resolvedSongs(viewModel).count),
                                 coverID: effectiveCoverArtId),
                    limitAlertShown: $showPinLimitAlert,
                    pinLabel: String(localized: "Pin Playlist", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                    unpinLabel: String(localized: "Unpin Playlist", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                )
                Button { showAddPlaylistToPlaylist = true } label: {
                    Label(String(localized: "Add to Playlist", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), systemImage: "text.badge.plus")
                }
                .disabled(songs.isEmpty || !isOnline)
            }
            Section {
                Button { enterEdit() } label: {
                    Label(String(localized: "Edit", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), systemImage: "pencil")
                }
                .disabled(!isOnline || viewModel?.playlistDetail == nil)
                sortMenu.disabled(songs.count < 2)
            }
            Section {
                queueButtons(songs)
                Button { playInstantMix(container: container, itemID: playlistId, source: .playlist) } label: {
                    Label(String(localized: "Instant Mix", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), systemImage: "wand.and.stars")
                }
                .disabled(!isOnline)
            }
            Section {
                Button(role: .destructive) { showDeletePlaylistConfirm = true } label: {
                    Label(String(localized: "Delete Playlist", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), systemImage: "trash")
                }
                .disabled(!isOnline)
            }
        } label: {
            moreGlyph
        }
        .menuOrder(.fixed)
        .lumaLegacyArtworkToolbarButtonStyle()
        .disabled(viewModel == nil)
        .accessibilityLabel(String(localized: "More options", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
    }

    @ViewBuilder
    private var downloadMenuButton: some View {
        if let vm = viewModel, !vm.isOffline {
            CollectionDownloadMenuButton(
                songs: vm.songs, isDownloading: vm.isDownloadingPlaylist, removeSymbol: "arrow.down.circle.fill",
                downloadAll: { await vm.downloadPlaylist() },
                downloadMissing: { await vm.downloadMissingTracks() },
                cancel: { await vm.cancelPlaylistDownload() },
                remove: { showDeleteAlert = true }
            )
            WatchDownloadMenuButton(order: WatchDownloadOrder(
                collection: .playlist(id: playlistId), title: displayedName, artworkID: coverArtId))
        }
    }

    @ViewBuilder
    private func queueButtons(_ songs: [DisplayableSong]) -> some View {
        Button { Task { await container?.playerService.playNext(songs) } } label: {
            DestinationMenuLabel.playNext(after: container?.playerState.currentTrack?.shownTitle)
        }
        .disabled(songs.isEmpty)
        Button { Task { await container?.playerService.addToQueue(songs) } } label: {
            DestinationMenuLabel.addToQueue(systemImage: "text.line.last.and.arrowtriangle.forward")
        }
        .disabled(songs.isEmpty)
    }

    private func shareButton(style: LumaShareButton.Style = .menu) -> some View {
        LumaShareButton(itemID: playlistId, style: style) {
            ShareSettings.shared.makeAlbumOptions(albumName: displayedName)
        }
    }

    /// The glyph over the cover: a plain symbol on Liquid Glass, a shadowed one before iOS 26
    /// (see `lumaArtworkToolbarGlyph`).
    private var moreGlyph: some View {
        Image(systemName: "ellipsis")
            .lumaArtworkToolbarGlyph(ink: headerTextColor, size: 34, pointSize: 15)
    }

    // MARK: - Sorting

    private var sortMenu: some View {
        Menu {
            ForEach(PlaylistSongSort.Field.allCases, id: \.self) { field in
                Toggle(isOn: Binding(get: { songSort.field == field }, set: { _ in
                    songSort = songSort.choosing(field)
                    songSort.save(playlistID: playlistId)
                })) {
                    Text(sortTitle(field))
                    // The selected order says which way it runs.
                    if songSort.field == field { Text(sortDirection(songSort)) }
                }
            }
        } label: {
            Label(String(localized: "Sort By", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), systemImage: "arrow.up.arrow.down")
        }
    }

    private func sortTitle(_ field: PlaylistSongSort.Field) -> String {
        switch field {
        case .playlistOrder: String(localized: "Playlist Order", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case .title: String(localized: "Title", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case .artist: String(localized: "Artist", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case .album: String(localized: "Album", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case .releaseDate: String(localized: "Release Date", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        }
    }

    private func sortDirection(_ sort: PlaylistSongSort) -> String {
        switch sort.field {
        case .playlistOrder:
            sort.reversed ? String(localized: "Reverse Order", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                : String(localized: "List Order", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case .releaseDate:
            sort.reversed ? String(localized: "Newest First", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                : String(localized: "Oldest First", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case .title, .artist, .album:
            sort.reversed ? String(localized: "Descending", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                : String(localized: "Ascending", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        }
    }
}
