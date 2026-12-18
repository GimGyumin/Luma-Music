// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftData
import SwiftSonic
import OSLog

/// Log channel for the add-music screens' load failures.

// MARK: - Album list (all / recently-added / recently-played)

struct AlbumListScreen: View {
    enum Feed: Hashable { case all, recentlyAdded, recentlyPlayed }
    let feed: Feed
    let heading: String

    @Environment(\.appContainer) private var appContainer
    @State private var loadedAlbums = [AlbumID3]()
    @State private var loadPhase: AddMusicLoadPhase = .loading

    private static let recentAlbumCount = 100

    var body: some View {
        List {
            if loadedAlbums.isEmpty {
                PhasePlaceholder(state: loadPhase, emptyMessage: "No albums")
            } else {
                ForEach(loadedAlbums) { entry in
                    LibraryLinks.album(entry, detail: entry.shownArtist)
                }
            }
        }
        .navigationTitle(heading)
        .navigationBarTitleDisplayModeInline()
        .task { await loadAlbums() }
    }

    private func loadAlbums() async {
        guard let library = appContainer?.libraryService else {
            loadPhase = .failed
            return
        }
        loadPhase = .loading
        do {
            let fetched = try await fetchAlbums(from: library)
            loadedAlbums = fetched
            loadedAlbums = await library.presentedAlbums(fetched)
            loadPhase = .settled(loadedAlbums)
        } catch {
            addMusicLog.error("[ADD-MUSIC] album list failed: \(error.logSummary, privacy: .public)")
            loadPhase = .failed
        }
    }

    private func fetchAlbums(from library: any LibraryServiceProtocol) async throws -> [AlbumID3] {
        switch feed {
        case .all: return try await library.allAlbums()
        case .recentlyAdded: return try await library.recentlyAddedAlbums(size: Self.recentAlbumCount)
        case .recentlyPlayed: return try await library.recentlyPlayedAlbums(size: Self.recentAlbumCount)
        }
    }
}

// MARK: - Artist list -> artist albums -> album songs

struct ArtistListScreen: View {
    @Environment(\.appContainer) private var appContainer
    @State private var loadedArtists = [ArtistID3]()
    @State private var loadPhase: AddMusicLoadPhase = .loading

    var body: some View {
        List {
            if loadedArtists.isEmpty {
                PhasePlaceholder(state: loadPhase, emptyMessage: "No artists")
            } else {
                ForEach(loadedArtists) { entry in
                    LibraryLinks.artist(entry)
                }
            }
        }
        .navigationTitle(Text("Artists"))
        .navigationBarTitleDisplayModeInline()
        .task { await loadArtists() }
    }

    private func loadArtists() async {
        guard let library = appContainer?.libraryService else {
            loadPhase = .failed
            return
        }
        loadPhase = .loading
        do {
            let index = try await library.artists()
            loadedArtists = index.flatMap { $0.artist }
            loadPhase = .settled(loadedArtists)
        } catch {
            addMusicLog.error("[ADD-MUSIC] artist list failed: \(error.logSummary, privacy: .public)")
            loadPhase = .failed
        }
    }
}

struct ArtistDiscographyScreen: View {
    let artistId: String
    let heading: String

    @Environment(\.appContainer) private var appContainer
    @State private var discography = [AlbumID3]()
    @State private var everySong = [DisplayableSong]()
    @State private var loadPhase: AddMusicLoadPhase = .loading

    var body: some View {
        List {
            if everySong.count > 0 {
                AddMusicAddAllSection(songs: everySong, wording: .songs)
            }
            if discography.isEmpty {
                PhasePlaceholder(state: loadPhase, emptyMessage: "No albums")
            } else {
                Section {
                    ForEach(discography) { entry in
                        LibraryLinks.album(entry, detail: entry.year.map { String($0) })
                    }
                }
            }
        }
        .navigationTitle(heading)
        .navigationBarTitleDisplayModeInline()
        .task { await loadDiscography() }
    }

    /// Albums first (they decide the phase); the artist's full track list follows on a best-effort basis.
    private func loadDiscography() async {
        guard let library = appContainer?.libraryService else {
            loadPhase = .failed
            return
        }
        loadPhase = .loading
        do {
            let artist = try await library.artist(id: artistId)
            discography = artist.album ?? []
            discography = await library.presentedAlbums(discography)
            loadPhase = .settled(discography)
            everySong = (try? await library.fetchAllTracks(forArtistID: artistId)) ?? []
        } catch {
            addMusicLog.error("[ADD-MUSIC] artist albums failed: \(error.logSummary, privacy: .public)")
            loadPhase = .failed
        }
    }
}

// MARK: - Playlist list -> playlist songs

struct PlaylistBrowseScreen: View {
    @Environment(\.appContainer) private var appContainer
    @State private var loadedPlaylists = [Playlist]()
    @State private var loadPhase: AddMusicLoadPhase = .loading

    var body: some View {
        List {
            if loadedPlaylists.isEmpty {
                PhasePlaceholder(state: loadPhase, emptyMessage: "No playlists")
            } else {
                ForEach(loadedPlaylists) { entry in
                    NavigationLink(value: AddMusicRoute.playlistSongs(id: entry.id, name: entry.name)) {
                        ArtworkTitleRow(artworkId: entry.coverArt ?? entry.id,
                                        headline: entry.name,
                                        detail: LumaCountLabel.songs(entry.songCount))
                    }
                }
            }
        }
        .navigationTitle(Text("Playlists"))
        .navigationBarTitleDisplayModeInline()
        .task { await loadPlaylists() }
    }

    private func loadPlaylists() async {
        guard let library = appContainer?.libraryService else {
            loadPhase = .failed
            return
        }
        loadPhase = .loading
        do {
            loadedPlaylists = try await library.playlists()
            loadPhase = .settled(loadedPlaylists)
        } catch {
            addMusicLog.error("[ADD-MUSIC] playlist list failed: \(error.logSummary, privacy: .public)")
            loadPhase = .failed
        }
    }
}

// MARK: - Downloads (offline SwiftData source)

struct DownloadsScreen: View {
    @Query(sort: \DownloadedTrack.title) private var downloaded: [DownloadedTrack]

    var body: some View {
        let offlineSongs = downloaded.map { DisplayableSong(from: $0) }
        List {
            if offlineSongs.isEmpty {
                PhasePlaceholder(state: .empty, emptyMessage: "No downloads")
            } else {
                AddMusicAddAllSection(songs: offlineSongs, wording: .plain)
                Section {
                    ForEach(offlineSongs) { PickableSongRow(song: $0) }
                }
            }
        }
        .navigationTitle(Text("Downloads"))
        .navigationBarTitleDisplayModeInline()
    }
}
