// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import OSLog
import SwiftSonic
import SwiftUI

extension PlaylistDetailView {
    // MARK: - Page layouts

    /// iPhone: the header scrolls with the songs. A List, because swipe-to-remove needs `onDelete`.
    var compactPlaylistBody: some View {
        List {
            playlistHeader(vm: viewModel)
                .plainPlaylistRow(background: .clear)
            playlistListRows
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .ignoresSafeArea(.container, edges: .top)
        .onScrollGeometryChange(for: PlaylistSearchModel.Zone.self) { geometry in
            PlaylistSearchModel.zone(offset: geometry.contentOffset.y + geometry.contentInsets.top)
        } action: { _, zone in
            search.scroll(to: zone)
        }
        .overlay(alignment: .top) { PlaylistSearchField(search: search) }
    }

    /// iPad: the header stays in a sidebar while the songs scroll.
    var desktopPlaylistBody: some View {
        HStack(alignment: .top, spacing: LumaSpacing.xxl) {
            playlistSidebar()
                .frame(width: LumaWideLayout.detailSidebarWidth, alignment: .top)
                .padding(.top, LumaSpacing.l)
            playlistSongList
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, LumaSpacing.xl)
    }

    /// iPhone Duo inner display (regular width and height on iPhone): the cover, title and play
    /// actions fill one half, centered as Music does, and the songs scroll beside the fold.
    var expandedPhonePlaylistBody: some View {
        LumaExpandedDetailSplit {
            LumaExpandedHeaderColumn { region in
                playlistSidebar(coverSize: LumaExpandedCanvas.headerArtworkEdge(for: region), alignment: .center)
            }
        } secondary: {
            playlistSongList.accessibilityIdentifier("playlist.expanded.tracks")
        }
    }

    private var playlistSongList: some View {
        List { playlistListRows }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
    }

    // MARK: - Rows

    @ViewBuilder
    private var playlistListRows: some View {
        if let vm = viewModel {
            let songs = search.filter(orderedSongs(vm))
            if songs.isEmpty {
                playlistPlaceholder(vm)
                    .listRowSeparator(.hidden)
                    .listRowBackground(bodyColor)
            } else {
                songRows(songs, vm: vm).transition(.opacity)
                let featured = search.isFiltering ? [] : FeaturedArtist.from(songs)
                if !featured.isEmpty {
                    featuredArtistsSection(featured).plainPlaylistRow(background: bodyColor)
                }
            }
        }
    }

    /// Why there is nothing to list: no search match or a playlist without songs. A failed
    /// load fills the page instead (see `playlistLoadFailure`).
    @ViewBuilder
    private func playlistPlaceholder(_ vm: PlaylistDetailViewModel) -> some View {
        if search.isFiltering {
            ContentUnavailableView.search(text: search.text)
        } else if playlistLoadFailure != nil {
            EmptyView()
        } else {
            let canAddMusic = !vm.isOffline && !vm.isGenerated && vm.playlistDetail != nil
            EmptyStateView(
                systemImage: "music.note.list",
                title: "Empty Playlist",
                subtitle: "This playlist doesn't have any tracks yet.",
                action: canAddMusic ? .init(label: String(localized: "Add Music", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)) { showAddMusic = true } : nil
            )
        }
    }

    /// Covers the page when the playlist could not load, whichever layout is in use.
    @ViewBuilder
    var playlistFailurePage: some View {
        if let vm = viewModel, let failure = playlistLoadFailure {
            ZStack {
                bodyColor.ignoresSafeArea()
                LoadFailureView(
                    title: String(localized: "Unable to Load Playlist", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                    message: vm.isGenerated ? String(localized: "Couldn’t build this mix right now.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale) : nil,
                    error: failure) { await vm.load() }
            }
        }
    }

    private func songRows(_ songs: [DisplayableSong], vm: PlaylistDetailViewModel) -> some View {
        let serverId = container?.serverState.activeServer?.id ?? UUID()
        let remove = removalAction(for: songs, vm: vm)
        return PlaylistSongRows(
            songs: songs,
            serverId: serverId,
            downloadingIds: vm.downloadingIds,
            titleColor: headerTextColor,
            secondaryColor: headerSecondaryColor,
            onTap: { index in play(songs, from: index) },
            onDownload: (vm.isOffline || vm.isDownloadingPlaylist) ? nil : { songId in
                Task { await vm.downloadSong(id: songId) }
            },
            onRemoveDownload: { songId in
                Task { try? await container?.downloadService.remove(songId: songId, serverId: serverId) }
            },
            onRemove: remove,
            onContextRemove: remove,
            onAddToPlaylist: { songToAddToPlaylist = $0 },
            rowBackground: bodyColor
        )
    }

    /// Nil when the songs cannot be removed: offline, in a generated mix, or while a search hides rows.
    private func removalAction(for songs: [DisplayableSong], vm: PlaylistDetailViewModel) -> ((Int) -> Void)? {
        guard !vm.isOffline, !vm.isGenerated, !search.isFiltering else { return nil }
        return { row in
            guard songs.indices.contains(row) else { return }
            // The server removes by position in the playlist, which a sorted page does not show.
            let position = songSort.isPlaylistOrder ? row : resolvedSongs(vm).firstIndex(of: songs[row])
            guard let position else { return }
            Task { await vm.removeTrack(at: position) }
        }
    }

    private func play(_ songs: [DisplayableSong], from index: Int) {
        Task {
            do {
                try await container?.playAvailable(songs, startIndex: index)
            } catch {
                Logger.player.error("[PLAYBACK] play failed: \(error.logSummary, privacy: .public)")
            }
        }
    }

    // MARK: - Sidebar

    private func playlistSidebar(
        coverSize: CGFloat = LumaWideLayout.heroCoverArtSize,
        alignment: HorizontalAlignment = .leading
    ) -> some View {
        VStack(alignment: alignment, spacing: LumaSpacing.l) {
            sidebarCover
                .frame(width: coverSize, height: coverSize)
                .id(coverRefreshID)
                .shadow(color: .black.opacity(0.35), radius: 24, y: 12)

            playlistTitleBlock(vm: viewModel, alignment: alignment)
            playlistActionBar(vm: viewModel, playMaxWidth: alignment == .leading ? .infinity : LumaAlbumLayout.insetPlayWidth)

            if let vm = viewModel, vm.isDownloadingPlaylist {
                PlaylistDownloadProgressView(
                    songs: vm.songs,
                    total: vm.songs.count,
                    serverId: container?.serverState.activeServer?.id ?? UUID(),
                    secondaryColor: headerSecondaryColor
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: alignment == .leading ? .leading : .center)
    }

    @ViewBuilder
    private var sidebarCover: some View {
        if let source = generatedSource {
            PersonalMixArtwork(kind: source.mixKind ?? .essentials)
        } else {
            CoverArtView(id: effectiveCoverArtId, size: 600, cornerRadius: LumaCornerRadius.large,
                         initialImage: initialCoverImage, contentMode: .fill)
        }
    }
}

private extension View {
    /// Edge to edge, without a separator.
    func plainPlaylistRow(background: Color) -> some View {
        listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(background)
    }
}
