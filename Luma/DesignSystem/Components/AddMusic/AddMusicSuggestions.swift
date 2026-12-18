// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftData
import SwiftSonic
import OSLog

/// Log channel for the add-music screens' load failures.

// MARK: - Suggested songs

/// The "Suggested Songs" section under the library categories, built only from the local catalog:
/// frequent plays by artists already in the playlist come first, then other frequent plays.
struct AddMusicSuggestions: View {
    @Environment(\.appContainer) private var appContainer
    @Environment(AddMusicSelection.self) private var picks
    @State private var suggested = [DisplayableSong]()

    var body: some View {
        Group {
            if !suggested.isEmpty {
                Section {
                    ForEach(suggested) { PickableSongRow(song: $0) }
                } header: {
                    Text("Suggested Songs").addMusicSectionHeading()
                }
            }
        }
        .task { await loadSuggestions() }
    }

    private func loadSuggestions() async {
        guard let catalog = appContainer?.libraryIndexService.searchableSnapshot?.songs, !catalog.isEmpty else { return }
        let inPlaylist = picks.existingIds
        let ranked = await Task.detached(priority: .utility) {
            Self.suggestions(from: catalog, excluding: inPlaylist)
        }.value
        suggested = ranked
    }

    /// Orders the catalog by (artist already in the playlist, favorited, play count), highest first,
    /// then keeps the top songs with no more than two per artist.
    private nonisolated static func suggestions(from catalog: [DisplayableSong],
                                                excluding inPlaylist: Set<String>) -> [DisplayableSong] {
        var catalogByID: [String: DisplayableSong] = [:]
        for song in catalog where catalogByID[song.id] == nil {
            catalogByID[song.id] = song
        }
        let playlistArtists = Set(inPlaylist.compactMap { catalogByID[$0]?.artist })

        func rank(_ song: DisplayableSong) -> (Int, Int, Int) {
            let sharesArtist = playlistArtists.contains(song.artist ?? "") ? 1 : 0
            let isFavorite = song.libraryStarred == nil ? 0 : 1
            return (sharesArtist, isFavorite, song.libraryPlayCount ?? 0)
        }

        let ordered = catalog
            .filter { !inPlaylist.contains($0.id) }
            .sorted { rank($0) > rank($1) }

        let suggestionLimit = 10
        let perArtistLimit = 2
        var takenPerArtist: [String: Int] = [:]
        var chosen: [DisplayableSong] = []
        for song in ordered {
            if chosen.count >= suggestionLimit { break }
            let artistKey = song.artist ?? ""
            let taken = takenPerArtist[artistKey] ?? 0
            if taken >= perArtistLimit { continue }
            takenPerArtist[artistKey] = taken + 1
            chosen.append(song)
        }
        return chosen
    }
}
