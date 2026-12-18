// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftData
import SwiftSonic
import OSLog

/// Log channel for the add-music screens' load failures.

let addMusicLog = Logger.library

// MARK: - Selection model

/// The songs picked so far in the add-music sheet, in the order they were picked. Injected into the
/// environment once at the sheet root so every pushed list reads and edits the same selection.
/// `existingIds` holds the playlist's current tracks: those rows are shown as already added and can
/// never be picked a second time.
@MainActor @Observable final class AddMusicSelection {
    private(set) var selected = [DisplayableSong]()
    let existingIds: Set<String>

    init(existingIds: [String]) {
        let current = Set(existingIds)
        self.existingIds = current
    }

    var count: Int { selected.count }

    func isSelected(_ song: DisplayableSong) -> Bool {
        position(of: song) != nil
    }

    func isExisting(_ song: DisplayableSong) -> Bool {
        existingIds.contains(song.id)
    }

    /// Picks `song`, or un-picks it when it is already picked. Songs already in the playlist are ignored.
    func toggle(_ song: DisplayableSong) {
        if isExisting(song) { return }
        if let index = position(of: song) {
            selected.remove(at: index)
        } else {
            selected.append(song)
        }
    }

    /// Picks every song of an album, artist or playlist at once, leaving out songs that are already
    /// in the playlist or already picked (including repeats within `songs` itself).
    func add(_ batch: [DisplayableSong]) {
        for candidate in batch where canPick(candidate) {
            selected.append(candidate)
        }
    }

    /// How many of `songs` a bulk add would still pick.
    func addableCount(in batch: [DisplayableSong]) -> Int {
        batch.reduce(into: 0) { total, candidate in
            if canPick(candidate) { total += 1 }
        }
    }

    private func canPick(_ song: DisplayableSong) -> Bool {
        !isExisting(song) && !isSelected(song)
    }

    private func position(of song: DisplayableSong) -> Int? {
        selected.firstIndex { $0.id == song.id }
    }
}

// MARK: - Navigation routes

/// Destinations pushed inside the sheet; one `navigationDestination` at the root resolves them all.
enum AddMusicRoute: Hashable {
    /// The library categories on the root screen.
    case allArtists, allAlbums, allSongs, allPlaylists, favorites, downloads, recentlyAdded, recentlyPlayed
    /// Drill-downs, each carrying the id to fetch and the title to show.
    case albumSongs(id: String, name: String), artistAlbums(id: String, name: String), playlistSongs(id: String, name: String)
}

/// The origin of a song list. Every case maps to exactly one fetch in the song picker.
enum AddMusicSongSource: Hashable {
    case album(id: String), artist(id: String), playlist(id: String)
    /// `favorites` lists the starred songs; `library` lists every song in the local catalog index, by title.
    case favorites, library
}

// MARK: - Sheet root

/// "Add to <playlist>" sheet in the style of Apple Music, for iOS and macOS. It mirrors the Home
/// library layout (Artists, Albums, Songs, Playlists, Favorites, Downloads, Recently Added, Recently
/// Played) in a pick-only mode: drill down to songs, tap `+` to pick, and confirm to add the whole
/// pick in one go. Playlists cannot be created or edited from here. Persisting the result is the
/// caller's `onCommit`, which keeps this view purely presentational.
struct AddMusicSheet: View {
    let playlistName: String
    /// Commit handler: receives the ordered new-song selection. Returns when the server replace is done.
    let onCommit: ([DisplayableSong]) async -> Void

    @Environment(\.dismiss) private var dismiss
    /// Shared with every pushed screen through the environment.
    @State private var picks: AddMusicSelection
    @State private var query = ""
    @State private var isCommitting = false

    init(playlistName title: String, existingTrackIds: [String], onCommit commit: @escaping ([DisplayableSong]) async -> Void) {
        _picks = State(initialValue: AddMusicSelection(existingIds: existingTrackIds))
        self.playlistName = title
        self.onCommit = commit
    }

    var body: some View {
        NavigationStack {
            Group {
                if isBrowsing {
                    libraryLayout
                } else {
                    SearchResultsScreen(term: query)
                }
            }
            .navigationDestination(for: AddMusicRoute.self) { destination in
                // The root toolbar is not inherited by pushed screens, so each one carries the confirm button too.
                screen(for: destination).toolbar { confirmItem }
            }
            .navigationTitle(Text("Add to \(playlistName)"))
            .navigationBarTitleDisplayModeInline()
            .toolbar { toolbarItems }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Find in library")
        }
        .environment(picks)
    }

    /// The library layout shows until the query has a character other than spaces; search results replace it after that.
    private var isBrowsing: Bool {
        query.trimmingCharacters(in: .whitespaces).isEmpty
    }

    // MARK: Root (Home "Library" layout, browse-only)

    private static let libraryCategories: [AddMusicLibraryCategory] = [
        AddMusicLibraryCategory(title: "Artists", symbol: "music.mic", destination: .allArtists),
        AddMusicLibraryCategory(title: "Albums", symbol: "square.stack", destination: .allAlbums),
        AddMusicLibraryCategory(title: "Songs", symbol: "music.note", destination: .allSongs),
        AddMusicLibraryCategory(title: "Playlists", symbol: "music.note.list", destination: .allPlaylists),
        AddMusicLibraryCategory(title: "Favorites", symbol: "star", destination: .favorites),
        AddMusicLibraryCategory(title: "Downloads", symbol: "arrow.down.circle", destination: .downloads),
        AddMusicLibraryCategory(title: "Recently Added", symbol: "clock", destination: .recentlyAdded),
        AddMusicLibraryCategory(title: "Recently Played", symbol: "play.circle", destination: .recentlyPlayed),
    ]

    /// The library categories first, then a few suggested songs with their own `+`.
    private var libraryLayout: some View {
        List {
            Section {
                ForEach(Self.libraryCategories, id: \.destination) { category in
                    LibraryCategoryRow(category: category)
                }
            } header: {
                Text("Library").addMusicSectionHeading()
            }
            AddMusicSuggestions()
        }
        .listStyle(.plain)
    }

    @ViewBuilder
    private func screen(for destination: AddMusicRoute) -> some View {
        switch destination {
        case .allArtists: ArtistListScreen()
        case .allAlbums: AlbumListScreen(feed: .all, heading: "Albums")
        case .recentlyAdded: AlbumListScreen(feed: .recentlyAdded, heading: "Recently Added")
        case .recentlyPlayed: AlbumListScreen(feed: .recentlyPlayed, heading: "Recently Played")
        case .allPlaylists: PlaylistBrowseScreen()
        case .downloads: DownloadsScreen()
        case .favorites: SongPickerScreen(origin: .favorites, heading: "Favorites")
        case .allSongs: SongPickerScreen(origin: .library, heading: allSongsTitle)
        case .albumSongs(let albumId, let albumName):
            SongPickerScreen(origin: .album(id: albumId), heading: albumName)
        case .playlistSongs(let playlistId, let playlistTitle):
            SongPickerScreen(origin: .playlist(id: playlistId), heading: playlistTitle)
        case .artistAlbums(let artistId, let artistName):
            ArtistDiscographyScreen(artistId: artistId, heading: artistName)
        }
    }

    /// Title of the full song list, resolved in the app's chosen UI language.
    private var allSongsTitle: String {
        String(localized: "Songs", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }

    @ToolbarContentBuilder
    private var toolbarItems: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            LumaToolbarCloseButton { dismiss() }
                .disabled(isCommitting)
        }
        confirmItem
    }

    /// Confirms the picks. Shared by the root screen and every pushed screen, so a song picked deep in
    /// the library can be confirmed without going back first.
    @ToolbarContentBuilder
    private var confirmItem: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) {
            if isCommitting {
                ProgressView().controlSize(.small)
            } else {
                LumaToolbarConfirmButton(isEnabled: !picks.selected.isEmpty) { commitPicks() }
            }
        }
    }

    /// Hands the picks to the caller, shows progress until the save returns, then closes the sheet.
    private func commitPicks() {
        Task {
            isCommitting = true
            let chosen = picks.selected
            await onCommit(chosen)
            isCommitting = false
            dismiss()
        }
    }
}
