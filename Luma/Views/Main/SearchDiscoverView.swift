// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.

import SwiftUI
import SwiftSonic

private func browseText(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
}

/// The browse catalogue of the active library, built off the main actor once
/// per index revision and shared by the Search page and its sub-pages.
@MainActor @Observable
final class LibraryBrowseStore {
    static let shared = LibraryBrowseStore()
    private(set) var catalog = LibraryBrowseCatalog()
    @ObservationIgnored private var scope: String?

    func load(_ container: AppContainer?) async {
        guard let index = container?.libraryIndexService else { return }
        let next = "\(container?.serverState.activeServer?.id.uuidString ?? "")|\(index.lastIndexedAt?.timeIntervalSince1970 ?? 0)"
        guard next != scope else { return }
        guard let snapshot = index.searchableSnapshot else {
            catalog = LibraryBrowseCatalog()
            return
        }
        let songs = snapshot.songs, albums = snapshot.albumCatalog ?? []
        let built = await Task.detached(priority: .utility) {
            LibraryBrowseCatalog.build(songs: songs, albums: albums)
        }.value
        guard !Task.isCancelled else { return }
        scope = next
        catalog = built
    }
}

nonisolated enum LibraryBrowseRoute: Hashable {
    case facet(LibraryBrowseCatalog.Facet)
    case entry(LibraryBrowseCatalog.Entry)
}

extension LibraryBrowseCatalog.Facet {
    var title: String {
        switch self {
        case .genre: browseText("Genres")
        case .era: browseText("Eras")
        case .mood: browseText("Moods")
        case .type: browseText("Release Types")
        case .sound: browseText("Sounds")
        }
    }

    var symbol: String {
        switch self {
        case .genre: "guitars.fill"
        case .era: "clock.fill"
        case .mood: "sparkles"
        case .type: "square.stack.fill"
        case .sound: "waveform"
        }
    }

    var tint: Color {
        switch self {
        case .genre: .pink
        case .era: .orange
        case .mood: .purple
        case .type: .blue
        case .sound: .teal
        }
    }
}

extension LibraryBrowseCatalog.Entry {
    var title: String {
        switch facet {
        case .genre, .mood:
            return key
        case .era:
            let decade = Int(key) ?? 0
            return String(format: browseText("%@s"), String(decade))
        case .type, .sound:
            switch LibraryBrowseCatalog.Kind(rawValue: key) {
            case .albums: return browseText("Albums")
            case .singles: return browseText("Singles & EPs")
            case .compilations: return browseText("Compilations")
            case .liveAlbums: return browseText("Live Albums")
            case .soundtracks: return browseText("Soundtracks")
            case .live: return browseText("Live Recordings")
            case .remix: return browseText("Remixes")
            case .acoustic: return browseText("Acoustic")
            case .instrumental: return browseText("Instrumentals")
            case nil: return key
            }
        }
    }

    var countText: String {
        facet == .type ? browseText("\(albumIDs.count) albums") : browseText("\(songCount) songs")
    }
}

/// Artwork from the library, or the facet's own colour and symbol without one.
private struct BrowseArtwork: View {
    let entry: LibraryBrowseCatalog.Entry
    var size: CGFloat = 52

    var body: some View {
        Group {
            if let cover = entry.coverArtID {
                CoverArtView(id: cover, size: Int(size * 3), tier: .thumb)
            } else {
                ZStack {
                    Rectangle().fill(entry.facet.tint.gradient)
                    Image(systemName: entry.facet.symbol)
                        .font(.system(size: size * 0.4, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: LumaCornerRadius.standard, style: .continuous))
        .accessibilityHidden(true)
    }
}

private struct BrowseEntryRow: View {
    let entry: LibraryBrowseCatalog.Entry

    var body: some View {
        HStack(spacing: LumaSpacing.m) {
            BrowseArtwork(entry: entry)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title).font(.lumaCellTitle).foregroundStyle(.primary).lineLimit(1)
                Text(entry.countText).font(.lumaCaption).foregroundStyle(.secondary)
            }
            Spacer(minLength: LumaSpacing.s)
            Image(systemName: "chevron.forward")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Below the recent searches: ways into the library, then its largest genres.
struct SearchDiscoverView: View {
    @Environment(\.appContainer) private var container
    private var store: LibraryBrowseStore { .shared }
    private static let genrePreview = 6

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 12)]

    var body: some View {
        let catalog = store.catalog
        VStack(alignment: .leading, spacing: LumaSpacing.xl) {
            if !catalog.availableFacets.isEmpty {
                VStack(alignment: .leading, spacing: LumaSpacing.m) {
                    header(browseText("Browse Music"))
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(catalog.availableFacets, id: \.self) { facet in
                            NavigationLink(value: LibraryBrowseRoute.facet(facet)) {
                                FacetCard(facet: facet, count: catalog.values(facet).count)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            let genres = catalog.values(.genre)
            if !genres.isEmpty {
                VStack(alignment: .leading, spacing: LumaSpacing.s) {
                    HStack {
                        header(browseText("Top Genres in Your Library"))
                        Spacer(minLength: LumaSpacing.s)
                        if genres.count > Self.genrePreview {
                            NavigationLink(value: LibraryBrowseRoute.facet(.genre)) {
                                Text(browseText("See All")).font(.lumaBody)
                            }
                        }
                    }
                    ForEach(genres.prefix(Self.genrePreview)) { entry in
                        NavigationLink(value: LibraryBrowseRoute.entry(entry)) { BrowseEntryRow(entry: entry) }
                            .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 24)
        .task(id: container?.libraryIndexService.lastIndexedAt) { await store.load(container) }
    }

    private func header(_ title: String) -> some View {
        Text(title).font(.lumaSectionTitle).accessibilityAddTraits(.isHeader)
    }

    private struct FacetCard: View {
        let facet: LibraryBrowseCatalog.Facet
        let count: Int

        var body: some View {
            HStack(spacing: LumaSpacing.m) {
                Image(systemName: facet.symbol)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(facet.tint)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                Text(facet.title).font(.lumaCellTitle).foregroundStyle(.primary).lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 58)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
    }
}

/// One facet's values, or one value's music.
struct LibraryBrowseView: View {
    let route: LibraryBrowseRoute
    @Environment(\.appContainer) private var container
    private var store: LibraryBrowseStore { .shared }

    var body: some View {
        Group {
            switch route {
            case .facet(let facet):
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(store.catalog.values(facet)) { entry in
                            NavigationLink(value: LibraryBrowseRoute.entry(entry)) { BrowseEntryRow(entry: entry) }
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .navigationTitle(facet.title)
            case .entry(let entry):
                LibraryBrowseResultsView(entry: entry)
                    .navigationTitle(entry.title)
            }
        }
        .miniPlayerBottomMargin()
        .lumaContentWidth()
        .task(id: container?.libraryIndexService.lastIndexedAt) { await store.load(container) }
    }
}

private struct LibraryBrowseResultsView: View {
    let entry: LibraryBrowseCatalog.Entry
    @Environment(\.appContainer) private var container
    @Namespace private var albumZoom
    @State private var albums: [AlbumID3] = []
    @State private var songs: [DisplayableSong] = []
    /// A long genre stays responsive; the rest is reachable through search.
    private static let songLimit = 200

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 14)]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LumaSpacing.xl) {
                if !albums.isEmpty {
                    VStack(alignment: .leading, spacing: LumaSpacing.m) {
                        Text(browseText("Albums")).font(.lumaSectionTitle).accessibilityAddTraits(.isHeader)
                        LazyVGrid(columns: columns, spacing: LumaSpacing.l) {
                            ForEach(albums) { album in
                                AlbumNavigationLink(album: album, namespace: albumZoom,
                                                    sourceContext: "browse") { sourceID, namespace in
                                    AlbumGridCell(album: album, zoomSourceId: sourceID, zoomNamespace: namespace)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                if !songs.isEmpty {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        Text(browseText("Songs")).font(.lumaSectionTitle).accessibilityAddTraits(.isHeader)
                            .padding(.bottom, LumaSpacing.s)
                        ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                            SongRow(song: song, index: index + 1, showCoverArt: true,
                                    onPlay: { play(from: index) })
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, LumaSpacing.s)
        }
        .task(id: container?.libraryIndexService.lastIndexedAt) { await load() }
    }

    private func load() async {
        guard let snapshot = container?.libraryIndexService.searchableSnapshot else { return }
        let entry = entry, allSongs = snapshot.songs, catalog = snapshot.albumCatalog ?? []
        let limit = Self.songLimit
        let result = await Task.detached(priority: .userInitiated) { () -> ([AlbumID3], [DisplayableSong]) in
            let wantedAlbums = Set(entry.albumIDs), wantedSongs = Set(entry.songIDs)
            let albums = ArtistAlbumCategorizer.sortedByNewest(catalog.filter { wantedAlbums.contains($0.id) })
            let songs = Array(allSongs.lazy.filter { wantedSongs.contains($0.id) }.prefix(limit))
            return (albums, songs)
        }.value
        guard !Task.isCancelled else { return }
        (albums, songs) = result
    }

    private func play(from index: Int) {
        let queue = songs
        guard queue.indices.contains(index), let player = container?.playerService else { return }
        Task {
            do { try await player.play(tracks: queue, startIndex: index) }
            catch { container?.toastService.showError(error.localizedDescription) }
        }
    }
}
