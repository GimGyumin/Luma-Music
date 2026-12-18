// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftData
import SwiftSonic
import OSLog

struct AlbumsListView: View {
    @Namespace private var albumNamespace
    @Environment(\.appContainer) private var container
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var listModel: LibraryPageModel<[AlbumID3]>?
    @State private var searchQuery = ""
    @State private var albumFilter: AlbumLibraryFilter
    @AppStorage("luma.albumSort") private var albumSort: AlbumSort = .name
    @AppStorage("luma.albumLayout") private var albumLayout: AlbumLayout = .grid
    /// Album IDs for the Favorites / Downloads filters, read by `AlbumFilterSourceReader` only
    /// while one of those filters is active. Unscoped `@Query`s here used to load every
    /// favorite and downloaded track of every server and re-render the list on each save.
    @State private var filterSourceIds: Set<String> = []
    /// Memo for `displayedAlbums`. The default filter classifies every album with
    /// regular expressions and the name sort is locale-aware; both ran again on
    /// every body pass, including each `@Query` save during downloads and every
    /// grid width change. Not observed: it is only a cache of a pure function.
    @State private var displayMemo = AlbumDisplayMemo()

    init(initialFilter: AlbumLibraryFilter = .albums) {
        _albumFilter = State(initialValue: initialFilter)
    }

    private var libraryGridInset: CGFloat {
        24
    }

    private var libraryGridRowGap: CGFloat {
        24
    }

    private var usesAlbumGrid: Bool {
        albumLayout == .grid
    }

    var body: some View {
        VStack(spacing: 0) {
            if albumFilter == .favorites || albumFilter == .downloads,
               let serverId = container?.serverState.activeServer?.id {
                AlbumFilterSourceReader(filter: albumFilter, serverId: serverId, ids: $filterSourceIds)
                    .id("\(albumFilter.rawValue):\(serverId)")
            }

            Group {
                if let model = listModel {
                    content(model)
                        .transition(.opacity)
                } else {
                    LoadingStateView()
                }
            }
            .lumaContentReveal(isReady: listModel.map { !($0.isLoading && $0.content.isEmpty) } ?? false)
            .navigationTitle(String(localized: "Albums", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            .navigationBarTitleDisplayModeLarge()
            .lumaLibrarySearch(
                text: $searchQuery,
                prompt: String(localized: "Search Albums", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
            )
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Picker("View", selection: $albumLayout) {
                            Label("Grid", systemImage: "square.grid.2x2").tag(AlbumLayout.grid)
                            Label("List", systemImage: "list.bullet").tag(AlbumLayout.list)
                        }
                        Divider()
                        Picker("Sort By", selection: $albumSort) {
                            ForEach(AlbumSort.allCases, id: \.self) { sortChoice in
                                Label(sortChoice.label, systemImage: sortChoice.systemImage).tag(sortChoice)
                            }
                        }
                    } label: {
                        Image(systemName: usesAlbumGrid ? "square.grid.2x2" : "list.bullet")
                    }
                    .accessibilityLabel("Album view and sorting")
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Picker("Albums", selection: $albumFilter) {
                            ForEach(AlbumLibraryFilter.allCases, id: \.self) { filterChoice in
                                Label(filterChoice.label, systemImage: filterChoice.systemImage).tag(filterChoice)
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel("Filter albums")
                }
            }
        }
        .lumaContentWidth()
        .task(id: container?.serverState.isOnline) { await prepareAndLoad() }
    }

    /// Creates the list model once, then loads while the server is reachable. Each
    /// load is traced; afterwards the page checks for album covers that changed
    /// since the last launch.
    private func prepareAndLoad() async {
        Logger.boot.notice("🟢 AlbumsListView task fired — activeServer=\(String(describing: container?.serverState.activeServer?.baseURL), privacy: .private) isOnline=\(String(describing: container?.serverState.isOnline), privacy: .public)")
        guard let library = container?.libraryService else {
            Logger.boot.error("🔴 AlbumsListView: container?.libraryService is nil — skipping")
            return
        }
        let model = listModel ?? LibraryPageModel.albums(from: library)
        if listModel == nil { listModel = model }
        let reachable = container?.serverState.isOnline == true
        if !reachable {
            Logger.boot.notice("🟡 AlbumsListView: isOnline=false — skipping load")
            return
        }
        let renderTrace = DiagnosticsCenter.shared.begin(.libraryRender)
        await model.load()
        let outcome: DiagnosticsResult = Task.isCancelled ? .cancelled : (model.error == nil ? .success : .failure)
        renderTrace.finish(outcome)
        container?.albumCoverPreloadService.reconcileChangedCovers()
    }

    @ViewBuilder
    private func content(_ model: LibraryPageModel<[AlbumID3]>) -> some View {
        if !model.content.isEmpty {
            populatedLibrary(model)
        } else if model.isLoading {
            LoadingStateView()
        } else if container?.serverState.isOnline == false {
            offlineLibrary
        } else if let loadError = model.error {
            LoadFailureView(
                title: String(localized: "Unable to Load Albums", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                error: loadError) { await model.load() }
        } else {
            EmptyStateView(
                systemImage: "square.stack",
                title: "No Albums",
                subtitle: "Your library appears to be empty."
            )
        }
    }

    @ViewBuilder
    private func populatedLibrary(_ model: LibraryPageModel<[AlbumID3]>) -> some View {
        if usesAlbumGrid {
            albumsGrid(model)
                .transition(.opacity)
        } else {
            albumsList(model)
                .transition(.opacity)
        }
    }

    /// Without a connection the downloads stand in; with no server at all there is
    /// nothing to fall back to.
    @ViewBuilder
    private var offlineLibrary: some View {
        if let activeServerID = container?.serverState.activeServer?.id {
            OfflineDownloadedAlbumsList(server: activeServerID)
        } else {
            LoadFailureView(
                title: String(localized: "No Internet Connection", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                message: String(localized: "Connect to your server to browse albums.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        }
    }

    /// Adaptive columns fill the column at any window width (Stage Manager,
    /// Split View, rotation) instead of width breakpoints read from a
    /// GeometryReader. Regular width keeps larger covers.
    private var albumGridColumns: [GridItem] {
        [GridItem(.adaptive(minimum: horizontalSizeClass == .regular ? 200 : 150), spacing: 16)]
    }

    @ViewBuilder
    private func albumsGrid(_ model: LibraryPageModel<[AlbumID3]>) -> some View {
        let shown = displayedAlbums(model.content)
        ScrollView {
            VStack(spacing: LumaSpacing.m) {
                playShuffleHeader(for: shown)
                if shown.isEmpty {
                    emptyFilteredAlbums
                        .padding(.top, LumaSpacing.xl)
                } else {
                    LazyVGrid(columns: albumGridColumns, spacing: libraryGridRowGap) {
                        ForEach(shown) { album in
                            AlbumNavigationLink(album: album, namespace: albumNamespace) { sourceID, namespace in
                                AlbumGridCell(album: album, zoomSourceId: sourceID, zoomNamespace: namespace)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, libraryGridInset)
            .padding(.top, LumaSpacing.s)
        }
        .refreshable { await model.load() }
        .miniPlayerBottomMargin()
        .lumaSoftTopScrollEdge()
    }

    @ViewBuilder
    private func albumsList(_ model: LibraryPageModel<[AlbumID3]>) -> some View {
        let shown = displayedAlbums(model.content)
        ScrollViewReader { scroller in
            List {
                Section {
                    playShuffleHeader(for: shown)
                }
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)

                if shown.isEmpty {
                    emptyFilteredAlbums
                        .listRowSeparator(.hidden)
                }

                if albumSort == .name {
                    ForEach(indexedAlbums(shown)) { section in
                        Section { albumRows(section.albums) }
                            .lumaSectionIndexLabel(section.letter)
                    }
                } else {
                    albumRows(shown)
                }
            }
            .listStyle(.plain)
            .refreshable { await model.load() }
            .miniPlayerBottomMargin()
            .lumaSoftTopScrollEdge()
            .lumaListIndex(letters: shown.availableAlphabetLetters(keyPath: \.localizedName),
                isVisible: shown.count >= 20 && albumSort == .name) { letter in
                guard let targetID = firstAlphabetItemID(forLetter: letter, in: shown, keyPath: \.localizedName) else { return }
                scroller.scrollTo(targetID, anchor: .top)
            }
        }
    }

    private struct AlbumIndexSection: Identifiable {
        let id: String
        let letter: String
        var albums: [AlbumID3]
    }

    private func indexedAlbums(_ albums: [AlbumID3]) -> [AlbumIndexSection] {
        // Preserve the selected locale's existing sort order, including non-Latin names.
        albums.reduce(into: []) { sections, album in
            let letter = alphabetFirstLetter(of: album.localizedName)
            if sections.last?.letter == letter {
                sections[sections.count - 1].albums.append(album)
            } else {
                sections.append(AlbumIndexSection(id: album.id, letter: letter, albums: [album]))
            }
        }
    }

    private func albumRows(_ rows: [AlbumID3]) -> some View {
        ForEach(rows) { album in
            AlbumNavigationLink(album: album, namespace: albumNamespace) { sourceID, namespace in
                AlbumRow(albumId: album.id, name: album.shownName, artist: album.shownArtist,
                    year: album.year, coverArtId: album.coverArt, zoomSourceId: sourceID, zoomNamespace: namespace)
            }
            .id(album.id)
        }
    }

    private func displayedAlbums(_ albums: [AlbumID3]) -> [AlbumID3] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let sourceIds: Set<String>? = {
            guard container?.serverState.activeServer?.id != nil else { return nil }
            switch albumFilter {
            case .albums, .compilations, .all: return nil
            case .favorites, .downloads: return filterSourceIds
            }
        }()
        let key = AlbumDisplayMemo.Key(revision: listModel?.revision ?? 0, count: albums.count,
                                       filter: albumFilter, sort: albumSort, query: query, sourceIds: sourceIds)
        if let cached = displayMemo.value(for: key) { return cached }
        let scoped = sourceIds.map { ids in albums.filter { ids.contains($0.id) } } ?? albums
        let categorized = scoped.filter(albumFilter.includes)
        let filtered = query.isEmpty ? categorized : categorized.filter {
            $0.name.localizedCaseInsensitiveContains(query)
                || ($0.artist?.localizedCaseInsensitiveContains(query) == true)
                || LocalizedTitleIndex.matches(query, album: $0.id, $0.name)
                || LocalizedTitleIndex.matches(query, artist: $0.artist)
        }
        let result = albumSort.sorted(filtered)
        displayMemo.store(result, for: key)
        return result
    }

    @ViewBuilder
    private var emptyFilteredAlbums: some View {
        if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ContentUnavailableView.search(text: searchQuery)
        } else if albumFilter == .compilations {
            ContentUnavailableView {
                Label("Compilations", systemImage: "square.stack.3d.up")
            } description: {
                Text("No compilations in the library.")
            }
        } else {
            ContentUnavailableView("No Albums", systemImage: "square.stack")
        }
    }

    @ViewBuilder
    private func playShuffleHeader(for shown: [AlbumID3]) -> some View {
        if let leadAlbum = shown.first {
            HStack(spacing: LumaSpacing.m) {
                libraryAction(title: "Play", systemImage: "play.fill") {
                    play(leadAlbum)
                }
                libraryAction(title: "Shuffle", systemImage: "shuffle") {
                    shuffleLibrary()
                }
            }
        }
    }

    private func libraryAction(
        title: LocalizedStringKey,
        systemImage: String,
        prominent: Bool = false,
        perform tapHandler: @escaping () -> Void
    ) -> some View {
        Button(action: tapHandler) {
            Label(title, systemImage: systemImage)
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
        }
        .lumaGlassAction(prominent: prominent)
    }

    /// Starts the first album in the current order from its opening track.
    private func play(_ album: AlbumID3) {
        let services = container
        Task {
            guard let services,
                  let detail = try? await services.libraryService.album(id: album.id),
                  let albumTracks = detail.song, !albumTracks.isEmpty else { return }
            let queue = albumTracks.map { DisplayableSong(from: $0) }
            try? await services.playerService.play(tracks: queue, startIndex: 0)
        }
    }

    /// Plays 100 random library tracks and turns shuffle on if it is off.
    private func shuffleLibrary() {
        let services = container
        Task {
            guard let services,
                  let randomPick = try? await services.libraryService.randomSongs(size: 100),
                  !randomPick.isEmpty else { return }
            let queue = randomPick.map { DisplayableSong(from: $0) }
            try? await services.playerService.play(tracks: queue, startIndex: 0)
            guard !services.playerState.isShuffled else { return }
            await services.playerService.toggleShuffle()
        }
    }
}

/// Server-scoped source IDs for the album list's Favorites / Downloads filters. Mounted only
/// while such a filter is active, so the default list observes no SwiftData query at all.
private struct AlbumFilterSourceReader: View {
    let filter: AlbumLibraryFilter
    let serverId: UUID
    @Binding var ids: Set<String>

    var body: some View {
        switch filter {
        case .favorites: AlbumFavoriteIDsReader(serverId: serverId, ids: $ids)
        case .downloads: AlbumDownloadIDsReader(serverId: serverId, ids: $ids)
        case .albums, .compilations, .all: EmptyView()
        }
    }
}

private struct AlbumFavoriteIDsReader: View {
    @Binding var ids: Set<String>
    @Query private var favorites: [FavoriteRecord]

    init(serverId: UUID, ids: Binding<Set<String>>) {
        _ids = ids
        let albumKind = FavoriteType.album.rawValue
        _favorites = Query(filter: #Predicate<FavoriteRecord> { record in
            record.serverId == serverId && record.itemType == albumKind
        })
    }

    var body: some View {
        Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
            .onChange(of: Set(favorites.map(\.itemId)), initial: true) { _, value in ids = value }
    }
}

private struct AlbumDownloadIDsReader: View {
    @Binding var ids: Set<String>
    @Query private var downloadedAlbums: [DownloadedAlbum]
    @Query private var downloadedTracks: [DownloadedTrack]

    init(serverId: UUID, ids: Binding<Set<String>>) {
        _ids = ids
        _downloadedAlbums = Query(filter: #Predicate<DownloadedAlbum> { record in record.serverId == serverId })
        _downloadedTracks = Query(filter: #Predicate<DownloadedTrack> { track in track.serverId == serverId })
    }

    var body: some View {
        Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
            .onChange(of: Set(downloadedAlbums.map(\.albumId)).union(downloadedTracks.compactMap(\.albumId)),
                      initial: true) { _, value in ids = value }
    }
}

/// One-entry memo for the album list's filtered and sorted view.
final class AlbumDisplayMemo {
    struct Key: Equatable {
        let revision: UInt64
        let count: Int
        let filter: AlbumLibraryFilter
        let sort: AlbumSort
        let query: String
        let sourceIds: Set<String>?
    }
    private var storedKey: Key?
    private var storedAlbums: [AlbumID3] = []

    /// The remembered result, only when it was computed for exactly this key.
    func value(for key: Key) -> [AlbumID3]? {
        guard storedKey == key else { return nil }
        return storedAlbums
    }

    func store(_ value: [AlbumID3], for key: Key) {
        storedAlbums = value
        storedKey = key
    }
}

enum AlbumLibraryFilter: String, CaseIterable {
    // Declaration order is the order of the filter menu.
    case albums, compilations, all, favorites, downloads

    func includes(_ album: AlbumID3) -> Bool {
        let isCompilation = { ArtistAlbumCategorizer.classify(album) == .compilations }
        switch self {
        case .albums: return !isCompilation()
        case .compilations: return isCompilation()
        case .all, .favorites, .downloads: return true
        }
    }

    var label: String {
        switch self {
        case .albums: "Albums"
        case .compilations: "Compilations"
        case .all: "All Albums"
        case .favorites: "Favorites"
        case .downloads: "Downloaded"
        }
    }

    var systemImage: String {
        switch self {
        case .albums, .all: "square.stack"
        case .compilations: "square.stack.3d.up"
        case .favorites: "star"
        case .downloads: "arrow.down.circle"
        }
    }
}

private enum AlbumLayout: String {
    case grid
    case list
}

// MARK: - Offline Albums

/// The albums saved for one server, shown when the library can't be reached.
private struct OfflineDownloadedAlbumsList: View {
    let serverId: UUID
    @Query private var savedAlbumRecords: [DownloadedAlbum]
    @Query private var savedTrackRecords: [DownloadedTrack]

    init(server: UUID) {
        serverId = server
        _savedAlbumRecords = Query(
            filter: #Predicate<DownloadedAlbum> { record in record.serverId == server },
            sort: [SortDescriptor(\DownloadedAlbum.name)]
        )
        _savedTrackRecords = Query(filter: #Predicate<DownloadedTrack> { record in record.serverId == server })
    }

    /// Album records and loose tracks merged into one entry per album.
    private var mergedAlbums: [DownloadedAlbumDisplay] {
        DownloadedAlbumMerger.merge(records: savedAlbumRecords, tracks: savedTrackRecords)
    }

    var body: some View {
        let entries = mergedAlbums
        if entries.isEmpty {
            LoadFailureView(
                title: String(localized: "No Internet Connection", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                message: String(localized: "No downloaded albums available. Download albums while online to listen offline.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        } else {
            List {
                Section("Downloaded Albums") {
                    ForEach(entries) { entry in
                        NavigationLink(value: HomeDestination.downloadedAlbum(entry)) {
                            AlbumRow(
                                albumId: entry.albumId,
                                name: entry.name,
                                artist: entry.artist.map(LocalizedTitles.shared.artist),
                                year: nil,
                                coverArtId: entry.coverArtId
                            )
                        }
                    }
                }
            }
            .listStyle(.plain)
        }
    }
}
