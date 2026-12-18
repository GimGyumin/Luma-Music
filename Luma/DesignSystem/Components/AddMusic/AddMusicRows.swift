// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftData
import SwiftSonic
import OSLog

/// Log channel for the add-music screens' load failures.

// MARK: - Library row

struct AddMusicLibraryCategory {
    let title: LocalizedStringKey
    let symbol: String
    let destination: AddMusicRoute
}

struct LibraryCategoryRow: View {
    let category: AddMusicLibraryCategory

    var body: some View {
        NavigationLink(value: category.destination) {
            HStack(spacing: LumaSpacing.l) {
                Image(systemName: category.symbol)
                    .font(.title3)
                    .foregroundStyle(.primary)
                    .frame(width: 32)
                    .accessibilityHidden(true)
                Text(category.title).font(.title3)
            }
            .padding(.vertical, LumaSpacing.xs)
        }
    }
}

extension Text {
    /// Large bold section title used above the library categories and the suggestions.
    func addMusicSectionHeading() -> some View {
        font(.title3.weight(.bold))
            .textCase(nil)
            .foregroundStyle(.primary)
    }
}

// MARK: - Song row (the leaf: tap `+` to select)

struct PickableSongRow: View {
    let song: DisplayableSong
    @Environment(AddMusicSelection.self) private var picks

    private enum PickState { case inPlaylist, picked, available }

    private var pickState: PickState {
        if picks.isExisting(song) { return .inPlaylist }
        return picks.isSelected(song) ? .picked : .available
    }

    var body: some View {
        Button {
            picks.toggle(song)
        } label: {
            rowLayout
        }
        .buttonStyle(.plain)
        .disabled(pickState == .inPlaylist)
    }

    private var rowLayout: some View {
        HStack(spacing: LumaSpacing.m) {
            CoverArtView(id: song.coverArtId ?? song.id, size: 96, cornerRadius: LumaCornerRadius.s)
                .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(song.shownTitle).font(.body).lineLimit(1)
                if let artistName = song.shownArtist {
                    Text(artistName).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: LumaSpacing.s)
            pickGlyph
        }
        .contentShape(Rectangle())
    }

    private var checkmark: Image { Image(systemName: "checkmark.circle.fill") }

    @ViewBuilder
    private var pickGlyph: some View {
        switch pickState {
        case .inPlaylist:
            checkmark.foregroundStyle(.tertiary)
        case .picked:
            checkmark.foregroundStyle(Color.lumaAccent)
        case .available:
            Image(systemName: "plus.circle").font(.title2).foregroundStyle(.primary)
        }
    }
}

/// "Add all" control above a song list. The artist screen words it as "Add all songs".
struct AddMusicAddAllSection: View {
    enum Wording { case plain, songs }

    let songs: [DisplayableSong]
    let wording: Wording
    @Environment(AddMusicSelection.self) private var picks

    var body: some View {
        let remaining = picks.addableCount(in: songs)
        Section {
            Button {
                picks.add(songs)
            } label: {
                switch wording {
                case .plain:
                    Label("Add all (\(remaining))", systemImage: "plus.circle.fill")
                case .songs:
                    Label("Add all songs (\(remaining))", systemImage: "plus.circle.fill")
                }
            }
            .disabled(remaining == 0)
        }
    }
}

// MARK: - Shared rows, links and load phase

/// Pushes for albums and artists, shared by the browse lists and the search results.
enum LibraryLinks {
    static func album(_ entry: AlbumID3, detail: String?) -> some View {
        NavigationLink(value: AddMusicRoute.albumSongs(id: entry.id, name: entry.name)) {
            ArtworkTitleRow(artworkId: entry.coverArt ?? entry.id, headline: entry.shownName, detail: detail)
        }
    }

    static func artist(_ entry: ArtistID3) -> some View {
        NavigationLink(value: AddMusicRoute.artistAlbums(id: entry.id, name: entry.name)) {
            ArtworkTitleRow(artworkId: entry.coverArt ?? entry.id, headline: entry.shownName, detail: nil)
        }
    }
}

struct ArtworkTitleRow: View {
    let artworkId: String
    let headline: String
    let detail: String?

    var body: some View {
        HStack(spacing: LumaSpacing.m) {
            CoverArtView(id: artworkId, size: 80, cornerRadius: LumaCornerRadius.standard)
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(headline).font(.lumaCellTitle).lineLimit(1)
                if let detail, !detail.isEmpty {
                    Text(detail).font(.lumaCellSubtitle).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }
}

enum AddMusicLoadPhase {
    case loading, loaded, empty, failed

    /// The phase after a successful fetch: `.empty` when nothing came back.
    static func settled<Items: Collection>(_ items: Items) -> AddMusicLoadPhase {
        items.isEmpty ? .empty : .loaded
    }
}

/// Placeholder row for a list that is loading, came back empty or failed.
struct PhasePlaceholder: View {
    let state: AddMusicLoadPhase
    let emptyMessage: String

    var body: some View {
        if case .loading = state {
            HStack {
                Spacer()
                ProgressView()
                Spacer()
            }
            .listRowSeparator(.hidden)
        } else {
            message
                .font(.lumaCellSubtitle)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .listRowSeparator(.hidden)
        }
    }

    private var message: Text {
        if case .failed = state {
            return Text("Couldn't load")
        }
        return Text(emptyMessage)
    }
}
