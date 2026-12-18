// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftData
import SwiftSonic

/// Every artist of the library, grouped by initial, with Favorites/Downloads filters and sorting.
struct ArtistListView: View {
    @Environment(\.appContainer) private var container
    @State private var listModel: LibraryPageModel<[ArtistIndex]>?
    @State private var searchQuery = String()
    @State private var artistFilter: ArtistLibraryFilter
    @AppStorage("luma.artistSort") private var sortOrder: ArtistSort = .name
    /// Favorites / Downloads filter sources, read only while that filter is active (see
    /// `ArtistFilterSourceReader`). Unscoped `@Query`s loaded every server's rows.
    @State private var filterSource = ArtistFilterSource()
    /// Memo for `displayedSections`: flattening, sorting and grouping the whole
    /// artist index ran again on every body pass, including each download save.
    @State private var sectionMemo = ArtistSectionMemo()

    init(initialFilter: ArtistLibraryFilter = .all) {
        _artistFilter = State(initialValue: initialFilter)
    }

    var body: some View {
        Group {
            if let model = listModel {
                browseContent(for: model)
                    .transition(.opacity)
            } else {
                LoadingStateView()
            }
        }
        .lumaContentReveal(isReady: listModel.map { !($0.isLoading && $0.content.isEmpty) } ?? false)
        .background {
            if artistFilter != .all, let serverId = container?.serverState.activeServer?.id {
                ArtistFilterSourceReader(filter: artistFilter, serverId: serverId, source: $filterSource)
                    .id("\(artistFilter.rawValue):\(serverId)")
            }
        }
        .lumaContentWidth()
        .navigationTitle(String(localized: "Artists", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        .navigationBarTitleDisplayModeLarge()
        .lumaLibrarySearch(
            text: $searchQuery,
            prompt: String(localized: "Search Artists", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        )
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("Artists", selection: $artistFilter) {
                        ForEach(ArtistLibraryFilter.allCases, id: \.self) { filter in
                            Label(filter.label, systemImage: filter.systemImage).tag(filter)
                        }
                    }
                    Divider()
                    Picker("Sort By", selection: $sortOrder) {
                        ForEach(ArtistSort.allCases, id: \.self) { choice in
                            Label(choice.label, systemImage: choice.systemImage).tag(choice)
                        }
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease")
                }
                .accessibilityLabel("Sort artists")
            }
        }
        .task(id: container?.serverState.isOnline) {
            guard let library = container?.libraryService else { return }
            if listModel == nil { listModel = LibraryPageModel.artists(from: library) }
            guard container?.serverState.isOnline == true, let model = listModel else { return }
            await model.load()
        }
    }

    @ViewBuilder
    private func browseContent(for model: LibraryPageModel<[ArtistIndex]>) -> some View {
        let indexIsEmpty = model.content.isEmpty
        if indexIsEmpty, model.isLoading {
            LoadingStateView()
        } else if indexIsEmpty, container?.serverState.isOnline == false {
            offlineFallback
        } else if indexIsEmpty, let loadError = model.error {
            LoadFailureView(
                title: String(localized: "Unable to Load Artists", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                error: loadError) { await model.load() }
        } else if indexIsEmpty {
            EmptyStateView(systemImage: "music.mic", title: "No Artists", subtitle: "Your library appears to be empty.")
        } else {
            artistList(model)
        }
    }

    /// Shown offline before any index was loaded: downloaded music, or an explanation.
    @ViewBuilder
    private var offlineFallback: some View {
        if let activeID = container?.serverState.activeServer?.id {
            OfflineBrowseContent(serverId: activeID)
        } else {
            LoadFailureView(
                title: String(localized: "No Internet Connection", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                message: String(localized: "Connect to your server to browse artists.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        }
    }

    private func artistList(_ model: LibraryPageModel<[ArtistIndex]>) -> some View {
        let sections = displayedSections(from: model.content)
        return ScrollViewReader { scroller in
            List {
                if sections.isEmpty {
                    ContentUnavailableView.search(text: searchQuery)
                        .listRowSeparator(.hidden)
                }

                ForEach(sections) { section in
                    Section(section.title) {
                        ForEach(section.artists) { entry in
                            NavigationLink(value: HomeDestination.artistById(id: entry.id, name: entry.name,
                                                                              coverArtId: entry.coverArt)) {
                                ArtistRow(artist: entry)
                            }
                            .artistLongPressMenu(entry)
                        }
                    }
                    .id(section.id)
                    .lumaSectionIndexLabel(section.title)
                }
            }
            .listStyle(.plain)
            .refreshable { await model.load() }
            .miniPlayerBottomMargin()
            .lumaSoftTopScrollEdge()
            .lumaListIndex(letters: Set(sections.map(\.title)),
                isVisible: sections.count >= 5 && sortOrder == .name) { initial in
                scroller.scrollTo(initial, anchor: .top)
            }
        }
        .transition(.opacity)
    }

    private func displayedSections(from indexes: [ArtistIndex]) -> [ArtistDisplaySection] {
        let allArtists = indexes.flatMap(\.artist)
        let sourceIds: Set<String>? = {
            guard container?.serverState.activeServer?.id != nil else { return nil }
            switch artistFilter {
            case .all: return nil
            case .favorites, .downloads: return filterSource.ids
            }
        }()
        let downloadedNames: Set<String> = artistFilter == .downloads ? filterSource.names : []
        let scoped = sourceIds.map { ids in
            allArtists.filter { ids.contains($0.id) || downloadedNames.contains($0.name) }
        } ?? allArtists
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = ArtistSectionMemo.Key(revision: listModel?.revision ?? 0, count: allArtists.count,
                                        filter: artistFilter, sort: sortOrder, searchTerm: query,
                                        sourceIds: sourceIds, downloadedNames: downloadedNames)
        if let cached = sectionMemo.value(for: key) { return cached }
        let sections = Self.sections(scoped: scoped, query: query, sort: sortOrder)
        sectionMemo.store(sections, for: key)
        return sections
    }

    private static func sections(scoped: [ArtistID3], query: String, sort artistSort: ArtistSort) -> [ArtistDisplaySection] {
        let filtered = query.isEmpty ? scoped : scoped.filter {
            $0.name.localizedCaseInsensitiveContains(query) || LocalizedTitleIndex.matches(query, artist: $0.name)
        }
        let sorted = artistSort.sorted(filtered)

        guard artistSort == .name else {
            return sorted.isEmpty ? [] : [ArtistDisplaySection(id: "all", title: "Artists", artists: sorted)]
        }

        let grouped = Dictionary(grouping: sorted) { artist -> String in
            guard let first = (LocalizedTitleIndex.translatedArtist(artist.name) ?? artist.sortName ?? artist.name).trimmingCharacters(in: .whitespacesAndNewlines).first else { return "#" }
            let letter = String(first).uppercased()
            return letter.rangeOfCharacter(from: .letters) == nil ? "#" : letter
        }
        return grouped.keys.sorted { lhs, rhs in
            if lhs == "#" { return false }
            if rhs == "#" { return true }
            return lhs.localizedStandardCompare(rhs) == .orderedAscending
        }.map { ArtistDisplaySection(id: $0, title: $0, artists: grouped[$0] ?? []) }
    }
}

struct ArtistFilterSource: Equatable {
    var ids: Set<String> = []
    var names: Set<String> = []
}

/// Server-scoped sources for the Favorites / Downloads filters, mounted only while active.
private struct ArtistFilterSourceReader: View {
    let filter: ArtistLibraryFilter
    let serverId: UUID
    @Binding var source: ArtistFilterSource

    var body: some View {
        switch filter {
        case .favorites: ArtistFavoriteIDsReader(serverId: serverId, source: $source)
        case .downloads: ArtistDownloadIDsReader(serverId: serverId, source: $source)
        case .all: EmptyView()
        }
    }
}

private struct ArtistFavoriteIDsReader: View {
    @Binding var source: ArtistFilterSource
    @Query private var favorites: [FavoriteRecord]

    init(serverId: UUID, source: Binding<ArtistFilterSource>) {
        _source = source
        let sid = serverId
        let artistType = FavoriteType.artist.rawValue
        _favorites = Query(filter: #Predicate<FavoriteRecord> { $0.serverId == sid && $0.itemType == artistType })
    }

    var body: some View {
        Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
            .onChange(of: ArtistFilterSource(ids: Set(favorites.map(\.itemId))), initial: true) { _, value in
                source = value
            }
    }
}

private struct ArtistDownloadIDsReader: View {
    @Binding var source: ArtistFilterSource
    @Query private var downloadedTracks: [DownloadedTrack]

    init(serverId: UUID, source: Binding<ArtistFilterSource>) {
        _source = source
        let ownerServer = serverId
        _downloadedTracks = Query(filter: #Predicate<DownloadedTrack> { track in track.serverId == ownerServer })
    }

    var body: some View {
        Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
            .onChange(of: ArtistFilterSource(ids: Set(downloadedTracks.compactMap(\.artistId)),
                                             names: Set(downloadedTracks.compactMap(\.artist))),
                      initial: true) { _, value in source = value }
    }
}

/// One-entry memo for the artist list's filtered, sorted and grouped sections.
private final class ArtistSectionMemo {
    struct Key: Equatable {
        let revision: UInt64
        let count: Int
        let filter: ArtistLibraryFilter
        let sort: ArtistSort
        let searchTerm: String
        let sourceIds: Set<String>?
        let downloadedNames: Set<String>
    }
    private var cachedKey: Key?
    private var cachedSections: [ArtistDisplaySection] = []

    func value(for key: Key) -> [ArtistDisplaySection]? { cachedKey == key ? cachedSections : nil }
    func store(_ sections: [ArtistDisplaySection], for key: Key) {
        cachedKey = key
        cachedSections = sections
    }
}

enum ArtistLibraryFilter: String, CaseIterable {
    case all, favorites, downloads

    var label: String {
        switch self {
        case .all: "All Artists"
        case .favorites: "Favorites"
        case .downloads: "Downloaded"
        }
    }

    var systemImage: String {
        switch self {
        case .all: "music.mic"
        case .favorites: "star"
        case .downloads: "arrow.down.circle"
        }
    }
}

private struct ArtistDisplaySection: Identifiable {
    let id: String
    let title: String
    let artists: [ArtistID3]
}

// MARK: - Offline Browse

/// One downloaded album as listed in the offline artist browser.
nonisolated struct OfflineAlbumSummary: Hashable, Identifiable, Sendable {
    let albumId: String
    let albumName: String
    let artistName: String?, coverArtId: String?
    let trackCount: Int

    var id: String { self.albumId }
}

/// A performer and the downloaded albums credited to them.
nonisolated struct OfflineArtistSummary: Hashable, Identifiable, Sendable {
    let name: String
    let albums: [OfflineAlbumSummary]

    var id: String { self.name }
}

/// Derives the offline artist/album hierarchy from DownloadedTrack — the single source of truth
/// for all offline content, regardless of whether it came from an album or a playlist download.
struct OfflineBrowseContent: View {
    let serverId: UUID
    @Query private var savedTracks: [DownloadedTrack]

    init(serverId: UUID) {
        self.serverId = serverId
        let ownerServer = serverId
        _savedTracks = Query(filter: #Predicate<DownloadedTrack> { $0.serverId == ownerServer })
    }

    /// Downloads with an album id folded into albums, then albums folded into artists,
    /// both levels sorted by name.
    private var offlineArtists: [OfflineArtistSummary] {
        var tracksByAlbum: [String: [DownloadedTrack]] = [:]
        for track in savedTracks {
            guard let albumKey = track.albumId else { continue }
            tracksByAlbum[albumKey, default: []].append(track)
        }
        let albums = tracksByAlbum.compactMap { albumKey, albumTracks -> OfflineAlbumSummary? in
            guard let lead = albumTracks.first else { return nil }
            return OfflineAlbumSummary(albumId: albumKey, albumName: lead.album ?? albumKey, artistName: lead.artist,
                                       coverArtId: lead.coverArtId, trackCount: albumTracks.count)
        }
        let albumsByArtist = Dictionary(grouping: albums) { $0.artistName ?? "Unknown Artist" }
        return albumsByArtist
            .map { artistName, artistAlbums in
                OfflineArtistSummary(name: artistName, albums: artistAlbums.sorted { $0.albumName < $1.albumName })
            }
            .sorted { $0.name < $1.name }
    }

    var body: some View {
        if savedTracks.isEmpty {
            LoadFailureView(
                title: String(localized: "No Internet Connection", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                message: String(localized: "No downloaded music available. Download albums or playlists while online to listen offline.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        } else {
            List {
                Section {
                    ForEach(offlineArtists) { summary in
                        NavigationLink(value: HomeDestination.offlineArtist(summary)) {
                            offlineArtistRow(summary)
                        }
                    }
                } header: {
                    Text("Downloaded Artists")
                }
            }
            .listStyle(.plain)
        }
    }

    private func offlineArtistRow(_ summary: OfflineArtistSummary) -> some View {
        let tile = RoundedRectangle(cornerRadius: LumaCornerRadius.s)
        return HStack(spacing: LumaSpacing.m) {
            Image(systemName: "music.mic")
                .font(.title2)
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .background(LumaColors.accentBackground)
                .clipShape(tile)
            VStack(alignment: .leading, spacing: 2) {
                Text(LocalizedTitles.shared.artist(summary.name))
                    .font(.lumaCellTitle)
                    .lineLimit(1)
                Text(LumaCountLabel.albums(summary.albums.count))
                    .font(.lumaCaption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, LumaSpacing.xs)
    }
}

/// The downloaded albums of one artist, while offline.
struct OfflineArtistAlbumsView: View {
    @Namespace private var zoomSpace
    let artist: OfflineArtistSummary

    var body: some View {
        List {
            ForEach(artist.albums) { entry in
                NavigationLink(value: HomeDestination.offlineAlbum(entry).albumZoom(sourceID: entry.albumId, namespace: zoomSpace)) {
                    AlbumRow(albumId: entry.albumId,
                             name: LocalizedTitles.shared.album(entry.albumId, entry.albumName),
                             artist: entry.artistName.map(LocalizedTitles.shared.artist),
                             year: nil, coverArtId: entry.coverArtId,
                             zoomSourceId: entry.albumId, zoomNamespace: zoomSpace)
                }
            }
        }
        .listStyle(.plain)
        .miniPlayerBottomMargin()
                .lumaSoftTopScrollEdge()
        .navigationTitle(LocalizedTitles.shared.artist(artist.name))
        .navigationBarTitleDisplayModeInline()
        .lumaContentWidth()
    }
}
