// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.

import Foundation
import SwiftSonic
import OSLog

@Observable
@MainActor
final class SearchViewModel {
    static let searchDebounce: Duration = .milliseconds(300)
    static let localSearchDebounce: Duration = .milliseconds(80)

    var searchResults: SearchResult3?
    var isSearching = false
    var isIndexing: Bool { !downloadsOnly && (libraryIndex?.isPreparing ?? false) }
    var searchError: UserFacingError?
    private(set) var isLoadingMore = false
    private(set) var localHits: LibraryIndexService.LocalHits = .init(artists: [], albums: [], playlists: [])
    private(set) var localSongs: [DisplayableSong] = []
    private(set) var isLocalOnly = false
    private(set) var rankedItems: [SearchResultItem] = []
    private(set) var filteredItems: [SearchResultItem] = []
    private var presentationGeneration: UInt64 = 0
    private var nativeResultIDs = Set<String>()

    private let libraryService: any LibraryServiceProtocol
    private weak var libraryIndex: LibraryIndexService?
    private let nativeSearch: (@MainActor (String, Int) async -> LibraryIndexService.LocalHits?)?
    private let downloads: (@MainActor (String) async -> [DisplayableSong])?
    private let personalSignals: (@MainActor () async -> [String: LibrarySearchRanking.Signals])?
    private let downloadedCollections: (@MainActor (String) async -> LibraryIndexService.LocalHits)?
    private var requestID: UInt64 = 0
    private var activeQuery = ""
    private var downloadsOnly = false
    private var nextPage = SearchPageRequest()
    private var localResultLimit = 80
    private var usingRemoteSearch = false
    private var localHasMore: Set<SearchCategory> = []

    init(
        libraryService: any LibraryServiceProtocol,
        libraryIndex: LibraryIndexService? = nil,
        downloads: (@MainActor (String) async -> [DisplayableSong])? = nil,
        personalSignals: (@MainActor () async -> [String: LibrarySearchRanking.Signals])? = nil,
        downloadedCollections: (@MainActor (String) async -> LibraryIndexService.LocalHits)? = nil,
        nativeSearch: (@MainActor (String, Int) async -> LibraryIndexService.LocalHits?)? = nil
    ) {
        self.libraryService = libraryService
        self.libraryIndex = libraryIndex
        self.downloads = downloads
        self.personalSignals = personalSignals
        self.downloadedCollections = downloadedCollections
        self.nativeSearch = nativeSearch
    }

    func prepareLocalIndex() {
        libraryIndex?.ensureIndexed(using: libraryService)
    }

    func retryLocalIndexIfNeeded() async {
        guard let libraryIndex, libraryIndex.lastError != nil else { return }
        await libraryIndex.rebuildAndWait(using: libraryService)
    }

    func search(query: String, serverReachable: Bool = true, downloadsOnly: Bool = false) async {
        requestID &+= 1
        let token = requestID
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        activeQuery = trimmed
        self.downloadsOnly = downloadsOnly
        searchResults = nil
        searchError = nil
        isSearching = !trimmed.isEmpty
        isLoadingMore = false
        nextPage = SearchPageRequest()
        localResultLimit = 80
        usingRemoteSearch = false
        localHasMore = []
        localHits = .init(artists: [], albums: [], playlists: [])
        localSongs = []
        rankedItems = []
        filteredItems = []
        nativeResultIDs = []
        isLocalOnly = !serverReachable || downloadsOnly
        guard !trimmed.isEmpty else {
            isLocalOnly = false
            return
        }
        defer { if token == requestID { isSearching = false } }

        do {
            // Local metadata responds quickly; keep a longer quiet period for HTTP.
            try await Task.sleep(for: Self.localSearchDebounce)
            guard token == requestID else { return }
            await refreshLocalResults()
            try Task.checkCancellation()
            guard token == requestID else { return }
            // Keep first-run search usable while the complete local catalog is being built.
            // Subsequent queries use the index once ready; offline queries keep local results.
            if let libraryIndex, !downloadsOnly {
                if libraryIndex.lastError == nil {
                    if libraryIndex.hasUsableIndex { return }
                    libraryIndex.ensureIndexed(using: libraryService)
                }
                if isLocalOnly {
                    if libraryIndex.lastError != nil { searchError = .searchIndexUnavailable }
                    return
                }
            }
            guard !isLocalOnly else { return }
            try await Task.sleep(for: Self.searchDebounce - Self.localSearchDebounce)
            guard token == requestID else { return }
            usingRemoteSearch = true
            let results = try await libraryService.search(trimmed, page: nextPage)
            try Task.checkCancellation()
            guard token == requestID else { return }
            append(results, request: nextPage)
            await updateResultOrder()
        } catch where Self.isCancellation(error) {
        } catch {
            guard token == requestID else { return }
            searchError = UserFacingError.from(error)
        }
    }

    /// Index completion refreshes only local hits, without restarting the server request.
    func refreshLocalResults(includeDownloads: Bool = true) async {
        guard !activeQuery.isEmpty else { return }
        let token = requestID
        let query = activeQuery
        let fullDownloads = downloadsOnly && downloadedCollections != nil
        async let downloaded = includeDownloads && !fullDownloads ? downloads?(query) : nil
        async let nativeReply = downloadsOnly ? nil : nativeSearch?(query, localResultLimit)
        var hits = downloadsOnly ? await downloadedCollections?(query) : await libraryIndex?.searchInBackground(
            query: query, limit: localResultLimit + 1)
        guard token == requestID, !Task.isCancelled else { return }
        if let local = hits {
            if fullDownloads { localSongs = local.songs }
            applyLocal(local)
            await updateResultOrder()
        }
        let native = await nativeReply
        guard token == requestID, !Task.isCancelled else { return }
        if let native, !native.isEmpty || !native.suggestions.isEmpty {
            // Expand additional semantic artist identities only if the indexed
            // lexical result did not already cover them.
            let lexicalArtists = Set(hits?.artists.map(\.id) ?? [])
            if native.artists.contains(where: { !lexicalArtists.contains($0.id) }), let libraryIndex {
                hits = await libraryIndex.searchInBackground(query: query, limit: localResultLimit + 1, seed: native)
                guard token == requestID, !Task.isCancelled else { return }
            }
            var merged = hits ?? .init(artists: [], albums: [], playlists: [])
            merged.artists += Self.unique(native.artists, excluding: merged.artists.map(\.id), id: \.id)
            merged.albums += Self.unique(native.albums, excluding: merged.albums.map(\.id), id: \.id)
            merged.songs += Self.unique(native.songs, excluding: merged.songs.map(\.id), id: \.id)
            merged.playlists += Self.unique(native.playlists, excluding: merged.playlists.map(\.id), id: \.id)
            merged.relatedIDs.formUnion(native.relatedIDs)
            merged.suggestions = native.suggestions
            nativeResultIDs = Set(native.artists.map { "artist:" + $0.id } + native.albums.map { "album:" + $0.id }
                + native.songs.map { "song:" + $0.id } + native.playlists.map { "playlist:" + $0.id })
            applyLocal(merged)
            await updateResultOrder()
        }
        let downloadedSongs = await downloaded
        guard token == requestID, !Task.isCancelled else { return }
        if let downloadedSongs, !downloadedSongs.isEmpty || !localSongs.isEmpty {
            localSongs = downloadedSongs
            await updateResultOrder()
        }
    }

    private func applyLocal(_ hits: LibraryIndexService.LocalHits) {
        localHits = hits
        localHasMore = []
        if hits.artists.count > localResultLimit { localHasMore.insert(.artists) }
        if hits.albums.count > localResultLimit { localHasMore.insert(.albums) }
        if hits.playlists.count > localResultLimit { localHasMore.insert(.playlists) }
        if hits.songs.count > localResultLimit { localHasMore.insert(.songs) }
    }

    private func updateResultOrder() async {
        let mergeTrace = DiagnosticsCenter.shared.begin(.searchMerge)
        var mergeResult = DiagnosticsResult.cancelled
        defer { mergeTrace.finish(Task.isCancelled ? .cancelled : mergeResult) }
        presentationGeneration &+= 1
        let generation = presentationGeneration
        let token = requestID
        let items = candidateSongs.map(SearchResultItem.song) + candidateArtists.map(SearchResultItem.artist)
            + candidateAlbums.map(SearchResultItem.album) + localHits.playlists.map(SearchResultItem.playlist)
        let query = activeQuery
        let signals = await personalSignals?() ?? [:]
        guard token == requestID, generation == presentationGeneration, !Task.isCancelled else { return }
        let fts = localHits.ftsRelevance
        let nativeIDs = nativeResultIDs
        let cap = !downloadsOnly && !usingRemoteSearch && libraryIndex?.hasUsableIndex == true ? localResultLimit : Int.max
        let related = localHits.relatedIDs
        let chartArtists = candidateArtists.prefix(12).map(\.name)
        let charts = await AppleMusicArtworkProvider.shared.cachedTopSongs(artists: chartArtists)
        guard token == requestID, generation == presentationGeneration, !Task.isCancelled else { return }
        let worker = Task.detached(priority: .userInitiated) {
            let started = ContinuousClock.now
            let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var matched: [String: [(Int, Int)]] = [:]
            var candidates = items.enumerated().map { offset, item in
                var candidate = item.candidate
                if let local = signals[item.id] {
                    candidate.signals.plays = max(candidate.signals.plays, local.plays)
                    candidate.signals.lastPlayed = [candidate.signals.lastPlayed, local.lastPlayed].compactMap { $0 }.max()
                    candidate.signals.favorite = candidate.signals.favorite || local.favorite
                }
                if case .song(let song) = item, let artist = song.artist, let album = song.albumName,
                   let tracks = charts[AppleMusicArtworkProvider.normalize(artist)] {
                    // Reject ambiguous releases, alternate edits and same-name recordings.
                    let matches = tracks.filter { $0.title.caseInsensitiveCompare(song.title) == .orderedSame
                        && $0.album.caseInsensitiveCompare(album) == .orderedSame
                        && abs(Double($0.durationMS) / 1000 - song.duration) < 1 }
                    if matches.count == 1, let track = matches.first {
                        matched[artist.lowercased() + "|" + String(track.position), default: []].append((offset, track.position))
                    }
                }
                return candidate
            }
            for group in matched.values where group.count == 1 {
                if let (offset, position) = group.first { candidates[offset].externalPosition = position }
            }
            let result = LibrarySearchRanking.rank(candidates, query: query, related: related, semantic: nativeIDs, fts: fts)
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--luma-search-diagnostics") {
                Logger.library.debug("Search query=\(query, privacy: .private) intent=\(result.intent) candidates=\(items.count) unique=\(byID.count) ranked=\(result.top.count) elapsed=\(String(describing: started.duration(to: .now)))")
                let positions = Dictionary(uniqueKeysWithValues: result.lexical.enumerated().map { ($1.id, $0) })
                for (index, hit) in result.top.prefix(20).enumerated() {
                    Logger.library.debug("Search rank=\(index + 1) type=\(hit.kind.rawValue) field=\(hit.field) tier=\(hit.tier) fts=\(hit.fts) personal=\(hit.personal, privacy: .private) external=\(hit.external) version=\(hit.version) score=\(hit.score) movement=\((positions[hit.id] ?? index) - index)")
                }
            }
            #endif
            var counts: [LibrarySearchRanking.Kind: Int] = [:]
            let visible = result.lexical.filter { hit in
                counts[hit.kind, default: 0] += 1
                return counts[hit.kind, default: 0] <= cap
            }
            let ids = Set(visible.map(\.id))
            return (result.top.filter { ids.contains($0.id) }.compactMap { byID[$0.id] },
                    visible.compactMap { byID[$0.id] })

        }
        let rows = await withTaskCancellationHandler {
            await worker.value
        } onCancel: { worker.cancel() }
        guard token == requestID, generation == presentationGeneration, !Task.isCancelled else { return }
        rankedItems = rows.0
        filteredItems = rows.1
        mergeResult = .success
    }

    func canLoadMore(_ category: SearchCategory) -> Bool {
        if !usingRemoteSearch, libraryIndex?.hasUsableIndex == true, !downloadsOnly {
            return category == .all ? !localHasMore.isEmpty : localHasMore.contains(category)
        }
        guard usingRemoteSearch, !isLocalOnly, searchResults != nil else { return false }
        switch category {
        case .all: return nextPage.artistCount > 0 || nextPage.albumCount > 0 || nextPage.songCount > 0
        case .artists: return nextPage.artistCount > 0
        case .albums: return nextPage.albumCount > 0
        case .songs: return nextPage.songCount > 0
        case .playlists: return false
        }
    }

    func loadMore(category: SearchCategory = .all) async {
        guard !isSearching, !isLoadingMore, canLoadMore(category) else { return }
        if !usingRemoteSearch {
            isLoadingMore = true
            defer { isLoadingMore = false }
            localResultLimit += 80
            await refreshLocalResults()
            return
        }
        let token = requestID
        var request = nextPage
        if category != .all {
            if category != .artists { request.artistCount = 0 }
            if category != .albums { request.albumCount = 0 }
            if category != .songs { request.songCount = 0 }
        }
        isLoadingMore = true
        searchError = nil
        defer { if token == requestID { isLoadingMore = false } }
        do {
            let page = try await libraryService.search(activeQuery, page: request)
            try Task.checkCancellation()
            guard token == requestID else { return }
            append(page, request: request)
            await updateResultOrder()
        } catch where Self.isCancellation(error) {
        } catch {
            guard token == requestID else { return }
            searchError = UserFacingError.from(error)
        }
    }

    private func append(_ page: SearchResult3, request: SearchPageRequest) {
        var artists = searchResults?.artist ?? []
        var albums = searchResults?.album ?? []
        var songs = searchResults?.song ?? []
        if request.artistCount > 0 {
            let received = page.artist ?? []
            let additions = Self.unique(received, excluding: artists.map(\.id), id: \.id)
            nextPage.artistOffset += received.count
            if additions.isEmpty { nextPage.artistCount = 0 }
            artists += additions
        }
        if request.albumCount > 0 {
            let received = page.album ?? []
            let additions = Self.unique(received, excluding: albums.map(\.id), id: \.id)
            nextPage.albumOffset += received.count
            if additions.isEmpty { nextPage.albumCount = 0 }
            albums += additions
        }
        if request.songCount > 0 {
            let received = page.song ?? []
            let additions = Self.unique(received, excluding: songs.map(\.id), id: \.id)
            nextPage.songOffset += received.count
            if additions.isEmpty { nextPage.songCount = 0 }
            songs += additions
        }
        // A short page needn't mean EOF: some servers cap counts below our requested size.
        // Empty/repeated pages stop paging, including servers that ignore offsets.
        searchResults = SearchResult3(artist: artists, album: albums, song: songs)
    }

    var artists: [LibraryIndexService.IndexedArtist] {
        let values = candidateArtists
        guard localHasMore.contains(.artists), !downloadsOnly, !usingRemoteSearch else { return values }
        let ids = Set(filteredItems.map(\.id))
        return values.filter { ids.contains("artist:" + $0.id) }
    }

    private var candidateArtists: [LibraryIndexService.IndexedArtist] {
        let remote = (searchResults?.artist ?? []).map {
            LibraryIndexService.IndexedArtist(id: $0.id, name: $0.name, coverArtId: $0.coverArt)
        }
        return remote + Self.unique(localHits.artists, excluding: remote.map(\.id), id: \.id)
    }

    private var candidateAlbums: [LibraryIndexService.IndexedAlbum] {
        let raw = searchResults?.album ?? []
        let remote = (libraryIndex?.presentedAlbums(raw) ?? AtmosAlbumPolicy.presented(raw)).map {
            LibraryIndexService.IndexedAlbum(id: $0.id, name: $0.name, artist: $0.artist, coverArtId: $0.coverArt)
        }
        return remote + Self.unique(localHits.albums, excluding: remote.map(\.id), id: \.id)
    }

    var songs: [DisplayableSong] {
        let values = candidateSongs
        guard localHasMore.contains(.songs), !downloadsOnly, !usingRemoteSearch else { return values }
        let ids = Set(filteredItems.map(\.id))
        return values.filter { ids.contains("song:" + $0.id) }
    }

    private var candidateSongs: [DisplayableSong] {
        let downloadedIDs = Set(localSongs.map(\.id))
        let remote = (searchResults?.song ?? []).map {
            DisplayableSong(from: $0, isDownloaded: downloadedIDs.contains($0.id))
        }
        let indexed = Self.unique(localHits.songs, excluding: remote.map(\.id), id: \.id)
            .map { $0.withDownloaded(downloadedIDs.contains($0.id)) }
        // One row per logical song: a matched Dolby Atmos variant folds into its stereo row.
        return AtmosVariantCatalogue.presentedSongs(
            remote + indexed + Self.unique(localSongs, excluding: remote.map(\.id) + indexed.map(\.id), id: \.id))
    }

    var suggestions: [String] {
        guard !activeQuery.isEmpty else { return [] }
        var result = [activeQuery]
        for value in localHits.suggestions where !result.contains(value) { result.append(value) }
        result = Array(result.prefix(3))
        if result.count == 3 { return result }
        for item in rankedItems {
            let name = item.title
            if !result.contains(name), name.localizedStandardContains(activeQuery) { result.append(name) }
            if result.count == 3 { break }
        }
        return result
    }

    private static func unique<T>(_ values: [T], excluding ids: [String], id: KeyPath<T, String>) -> [T] {
        var seen = Set(ids)
        return values.filter { seen.insert($0[keyPath: id]).inserted }
    }

    private static func isCancellation(_ error: any Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        if let sse = error as? SwiftSonicError, case .network(let urlError) = sse, urlError.code == .cancelled { return true }
        return false
    }
}
