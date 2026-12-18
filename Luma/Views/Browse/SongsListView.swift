// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftData
import SwiftSonic
import SwiftUI

/// Every song in the library, sortable and narrowed to favorites or downloads from the toolbar.
struct SongsListView: View {
    @Environment(\.appContainer) private var container
    @State private var viewModel: SongsListViewModel?
    @State private var sourceAccountRevision: UInt64?
    @State private var songToAddToPlaylist: DisplayableSong?
    @State private var searchText = ""
    /// The order is remembered (like `luma.albumSort` and `luma.artistSort`). The filter is not, so
    /// the page always opens on the full library.
    @AppStorage("luma.songSort") private var songSort: SongSort = .title
    @State private var songFilter: SongListFilter

    init(initialFilter: SongListFilter = .allSongs) {
        _songFilter = State(initialValue: initialFilter)
    }

    private var isOnline: Bool { container?.serverState.isOnline == true }
    private var query: String { searchText.trimmingCharacters(in: .whitespacesAndNewlines) }

    private struct LoadTrigger: Equatable {
        let account: UInt64
        let isOnline: Bool
    }

    var body: some View {
        Group {
            if let viewModel {
                content(viewModel).transition(.opacity)
            } else {
                LoadingStateView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .lumaContentReveal(isReady: viewModel.map { !isWaiting($0) } ?? false)
        .navigationTitle(String(localized: "Songs", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        .navigationBarTitleDisplayModeLarge()
        .lumaLibrarySearch(
            text: $searchText,
            prompt: String(localized: "Search Songs", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        )
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { SongSortMenu(sort: $songSort) }
            ToolbarItem(placement: .topBarTrailing) { SongFilterMenu(filter: $songFilter) }
        }
        .lumaContentWidth()
        .task(id: LoadTrigger(account: container?.serverState.accountRevision ?? 0, isOnline: isOnline)) {
            await synchronize()
        }
        .onChange(of: songSort) { viewModel?.setSort(songSort) }
        .onChange(of: songFilter) { Task { await viewModel?.setFilter(songFilter) } }
    }

    // MARK: - Loading

    private func isWaiting(_ model: SongsListViewModel) -> Bool {
        (model.isLoading || model.isLoadingFilterSource) && model.allSongs.isEmpty
    }

    /// Builds a fresh model for a new account; after that, coming back online only refreshes it.
    private func synchronize() async {
        guard let container else { return }
        let account = container.serverState.accountRevision
        if let viewModel, sourceAccountRevision == account {
            guard isOnline || songFilter == .downloads else { return }
            await viewModel.load()
            viewModel.setSort(songSort)
            return
        }
        sourceAccountRevision = account
        let model = SongsListViewModel(
            libraryService: container.libraryService, modelContainer: container.modelContainer,
            serverState: container.serverState, downloadService: container.downloadService
        )
        viewModel = model
        model.setSort(songSort)
        if songFilter != .allSongs {
            await model.setFilter(songFilter)
        } else if isOnline {
            await model.load()
        }
    }

    // MARK: - States

    @ViewBuilder
    private func content(_ model: SongsListViewModel) -> some View {
        if !model.allSongs.isEmpty {
            songsList(model).transition(.opacity)
        } else if isWaiting(model) {
            LoadingStateView()
        } else if container?.serverState.isOnline == false, model.filter != .downloads {
            LoadFailureView(
                title: String(localized: "No Internet Connection", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                message: String(localized: "Connect to your server to browse songs.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        } else if let error = model.error {
            LoadFailureView(
                title: String(localized: "Unable to Load Songs", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                error: error) { await model.load() }
        } else {
            emptyState(for: model.filter)
        }
    }

    /// The toolbar stays available, so a filter with nothing in it can be switched back.
    private func emptyState(for filter: SongListFilter) -> EmptyStateView {
        switch filter {
        case .allSongs:
            EmptyStateView(systemImage: "music.note", title: "No Songs", subtitle: "Your library appears to be empty.")
        case .favorites:
            EmptyStateView(systemImage: "star", title: "No Favorites", subtitle: "Songs you favorite will appear here.")
        case .downloads:
            EmptyStateView(systemImage: "arrow.down.circle", title: "Nothing Downloaded",
                           subtitle: "Music you download for offline listening will appear here.")
        }
    }

    // MARK: - List

    /// What the list shows, in the order it plays.
    private struct Page {
        let songs: [DisplayableSong]
        let sections: [SongAlphabetSection]
    }

    private func page(_ model: SongsListViewModel) -> Page {
        // Without a search the model already holds these sections. Grouping the whole library again
        // on every render repeated that work for each loading-state change.
        if query.isEmpty, songSort.groupsAlphabetically, model.sort == songSort, !model.sections.isEmpty {
            return Page(songs: model.allSongs, sections: model.sections)
        }
        let matches = matchingSongs(model.allSongs)
        let sections = SongAlphabetSection.grouped(matches, sort: songSort, locale: AppUILanguage.locale)
        return Page(songs: songSort.groupsAlphabetically ? sections.flatMap(\.songs) : matches, sections: sections)
    }

    private func songsList(_ model: SongsListViewModel) -> some View {
        let page = page(model)
        return ScrollViewReader { proxy in
            List {
                Section { playShuffleHeader(page.songs) }
                if page.songs.isEmpty {
                    ContentUnavailableView.search(text: searchText).listRowSeparator(.hidden)
                } else if songSort.groupsAlphabetically {
                    ForEach(page.sections) { section in
                        Section {
                            rows(section.songs, startingAt: section.startIndex, in: page.songs, model: model)
                        } header: {
                            Text(section.letter)
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(.primary)
                                .textCase(nil)
                        }
                        .id(section.letter)
                        .lumaSectionIndexLabel(section.letter)
                    }
                } else {
                    // "Date Added" is one newest-first list: no letters and no jump bar.
                    rows(page.songs, startingAt: 0, in: page.songs, model: model)
                }
            }
            .listStyle(.plain)
            .refreshable { await model.load() }
            .miniPlayerBottomMargin()
            .lumaSoftTopScrollEdge()
            .lumaListIndex(letters: Set(page.sections.map(\.letter)),
                           isVisible: songSort.groupsAlphabetically && page.songs.count >= 20) { letter in
                proxy.scrollTo(letter, anchor: .top)
            }
            .sheet(item: $songToAddToPlaylist) { AddToPlaylistSheet(song: $0) }
        }
    }

    /// Tapping a row plays the whole list from there. Nearing the end loads the next page.
    private func rows(
        _ songs: [DisplayableSong], startingAt start: Int, in queue: [DisplayableSong], model: SongsListViewModel
    ) -> some View {
        ForEach(Array(songs.enumerated()), id: \.element.id) { offset, song in
            let position = start + offset
            SongRow(
                song: song,
                index: position + 1,
                showCoverArt: true,
                onAddToPlaylist: { songToAddToPlaylist = $0 },
                showsEllipsisInsteadOfDuration: true,
                onPlay: { play(queue, from: position) }
            )
            .contentShape(Rectangle())
            .onAppear {
                guard searchText.isEmpty, position >= model.allSongs.count - 10 else { return }
                Task { await model.loadMoreIfNeeded() }
            }
        }
    }

    @ViewBuilder
    private func playShuffleHeader(_ songs: [DisplayableSong]) -> some View {
        if !songs.isEmpty {
            HStack(spacing: LumaSpacing.m) {
                Button { play(songs, from: 0) } label: { headerLabel("Play", systemImage: "play.fill") }
                    .lumaGlassAction(prominent: true)
                Button { shuffle(songs) } label: { headerLabel("Shuffle", systemImage: "shuffle") }
                    .lumaGlassAction()
            }
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .padding(.vertical, LumaSpacing.xs)
        }
    }

    private func headerLabel(_ title: LocalizedStringKey, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
    }

    // MARK: - Actions

    private func play(_ songs: [DisplayableSong], from index: Int) {
        guard songs.indices.contains(index) else { return }
        Task { try? await container?.playerService.play(tracks: songs, startIndex: index) }
    }

    private func shuffle(_ songs: [DisplayableSong]) {
        guard let container, let start = songs.indices.randomElement() else { return }
        Task {
            try? await container.playerService.play(tracks: songs, startIndex: start)
            if !container.playerState.isShuffled { await container.playerService.toggleShuffle() }
        }
    }

    private func matchingSongs(_ songs: [DisplayableSong]) -> [DisplayableSong] {
        let query = query
        guard !query.isEmpty else { return songs }
        return songs.filter { song in
            [song.title, song.artist, song.albumName].contains { $0?.localizedCaseInsensitiveContains(query) == true }
                || LocalizedTitleIndex.matches(query, song: song.id, song.title)
                || LocalizedTitleIndex.matches(query, album: song.albumId, song.albumName)
                || LocalizedTitleIndex.matches(query, artist: song.artist)
        }
    }
}
