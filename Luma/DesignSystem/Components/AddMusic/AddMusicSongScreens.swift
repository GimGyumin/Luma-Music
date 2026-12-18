// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftData
import SwiftSonic
import OSLog

/// Log channel for the add-music screens' load failures.

// MARK: - Song picker (leaf list for album / artist-all / playlist / favorites)

struct SongPickerScreen: View {
    let origin: AddMusicSongSource
    let heading: String

    @Environment(\.appContainer) private var appContainer
    @State private var tracks = [DisplayableSong]()
    @State private var loadPhase: AddMusicLoadPhase = .loading

    var body: some View {
        List {
            if tracks.isEmpty {
                PhasePlaceholder(state: loadPhase, emptyMessage: "No songs")
            } else {
                AddMusicAddAllSection(songs: tracks, wording: .plain)
                Section {
                    ForEach(tracks) { PickableSongRow(song: $0) }
                }
            }
        }
        .navigationTitle(heading)
        .navigationBarTitleDisplayModeInline()
        .task(id: origin) { await loadSongs() }
    }

    private func loadSongs() async {
        guard let library = appContainer?.libraryService else {
            loadPhase = .failed
            return
        }
        loadPhase = .loading
        do {
            tracks = try await fetchSongs(from: library)
            loadPhase = .settled(tracks)
        } catch {
            addMusicLog.error("[ADD-MUSIC] song load failed: \(error.logSummary, privacy: .public)")
            loadPhase = .failed
        }
    }

    private func fetchSongs(from library: any LibraryServiceProtocol) async throws -> [DisplayableSong] {
        switch origin {
        case .album(let albumId):
            return try await Self.displayable(library.album(id: albumId).song)
        case .artist(let artistId):
            return try await library.fetchAllTracks(forArtistID: artistId)
        case .playlist(let playlistId):
            return try await Self.displayable(library.playlist(id: playlistId).entry)
        case .favorites: return try await Self.displayable(library.getStarred2().song)
        case .library:
            let catalog = appContainer?.libraryIndexService.searchableSnapshot?.songs ?? []
            return await Task.detached(priority: .userInitiated) {
                Self.titleOrdered(catalog)
            }.value
        }
    }

    /// Server songs as rows; a missing list is an empty one.
    private static func displayable(_ songs: [Song]?) -> [DisplayableSong] {
        (songs ?? []).map { DisplayableSong(from: $0) }
    }

    private nonisolated static func titleOrdered(_ catalog: [DisplayableSong]) -> [DisplayableSong] {
        catalog.sorted { lhs, rhs in
            lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
    }
}

// MARK: - Search results

struct SearchResultsScreen: View {
    let term: String

    @Environment(\.appContainer) private var appContainer
    @State private var found: SearchResult3?
    @State private var loadPhase: AddMusicLoadPhase = .loading

    /// Pause before querying the server so typing does not send one search3 call per keystroke.
    private static let debounce: Duration = .milliseconds(300)

    var body: some View {
        List {
            if let found {
                sections(for: found)
            } else {
                PhasePlaceholder(state: loadPhase, emptyMessage: "No results")
            }
        }
        .task(id: term) { await runSearch() }
    }

    @ViewBuilder
    private func sections(for hits: SearchResult3) -> some View {
        let albumHits = hits.album ?? []
        let artistHits = hits.artist ?? []
        let songHits = (hits.song ?? []).map { DisplayableSong(from: $0) }
        if albumHits.count > 0 {
            Section {
                ForEach(albumHits) { entry in
                    LibraryLinks.album(entry, detail: entry.shownArtist)
                }
            } header: {
                Text("Albums")
            }
        }
        if artistHits.count > 0 {
            Section {
                ForEach(artistHits) { entry in
                    LibraryLinks.artist(entry)
                }
            } header: {
                Text("Artists")
            }
        }
        if songHits.count > 0 {
            Section {
                ForEach(songHits) { PickableSongRow(song: $0) }
            } header: {
                Text("Songs")
            }
        }
        if albumHits.isEmpty && artistHits.isEmpty && songHits.isEmpty {
            PhasePlaceholder(state: .empty, emptyMessage: "No results")
        }
    }

    private func runSearch() async {
        guard let library = appContainer?.libraryService else {
            loadPhase = .failed
            return
        }
        try? await Task.sleep(for: Self.debounce)
        if Task.isCancelled { return }
        loadPhase = .loading
        do {
            found = try await library.search(term)
            loadPhase = .loaded
        } catch {
            addMusicLog.error("[ADD-MUSIC] search failed: \(error.logSummary, privacy: .public)")
            loadPhase = .failed
        }
    }
}
