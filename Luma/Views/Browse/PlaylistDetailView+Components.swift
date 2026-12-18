// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic
import SwiftData
import OSLog
import UniformTypeIdentifiers

/// Observes only the downloaded rows of the given songs on one server, so a save
/// elsewhere in the library doesn't re-render a playlist page.
private func storedTracksQuery(serverID: UUID, songIDs: [String]) -> Query<DownloadedTrack, [DownloadedTrack]> {
    Query(filter: #Predicate<DownloadedTrack> { stored in
        stored.serverId == serverID && songIDs.contains(stored.songId)
    })
}

// MARK: - Download progress sub-view

struct PlaylistDownloadProgressView: View {
    let songs: [DisplayableSong]
    let total: Int
    let secondaryColor: Color

    @Query private var downloadedTracks: [DownloadedTrack]

    init(songs: [DisplayableSong], total: Int, serverId: UUID, secondaryColor: Color) {
        self.songs = songs
        self.total = total
        self.secondaryColor = secondaryColor
        _downloadedTracks = storedTracksQuery(serverID: serverId, songIDs: songs.map(\.id))
    }

    /// How many of this playlist's songs already have a stored file.
    var downloaded: Int {
        let storedIDs = Set(downloadedTracks.map(\.songId))
        return songs.reduce(0) { tally, song in
            storedIDs.contains(song.id) ? tally + 1 : tally
        }
    }

    var body: some View {
        let completed = downloaded
        VStack(spacing: LumaSpacing.xs) {
            if completed > 0 {
                progressLines(completed: completed)
            } else {
                startingLine
            }
        }
        .frame(minHeight: 44)
    }

    private var startingLine: some View {
        HStack(spacing: LumaSpacing.s) {
            ProgressView().scaleEffect(0.8)
            captionStyled(Text("Starting download…"))
        }
    }

    @ViewBuilder
    private func progressLines(completed: Int) -> some View {
        let upperBound = Double(max(total, 1))
        ProgressView(value: Double(completed), total: upperBound)
            .progressViewStyle(.linear)
            .tint(Color.lumaAccent)
            .frame(maxWidth: 280)
        captionStyled(Text("Downloading \(completed)/\(total) tracks"))
    }

    private func captionStyled(_ text: Text) -> some View {
        text
            .font(.lumaCaption)
            .foregroundStyle(secondaryColor)
    }
}

// MARK: - Live download indicator rows

/// Rows for a playlist's songs. Download state is read live from the store, so a
/// finished download updates its row without the view model reloading.
struct PlaylistSongRows: View {
    let songs: [DisplayableSong]
    let downloadingIds: Set<String>
    let titleColor: Color
    let secondaryColor: Color
    let showsAlbum: Bool
    let onTap: (Int) -> Void
    let onDownload: ((String) -> Void)?
    let onRemoveDownload: ((String) -> Void)?
    let onRemove: ((Int) -> Void)?
    let onReorder: ((IndexSet, Int) -> Void)?
    let onContextRemove: ((Int) -> Void)?
    let onAddToPlaylist: ((DisplayableSong) -> Void)?
    /// Opaque fill given to every row so the list hides the fixed full-bleed cover
    /// behind it while scrolling. Nil keeps the standard row background, which the
    /// macOS detail uses because it has no such cover.
    let rowBackground: Color?

    @Environment(\.appContainer) private var container
    @Query private var downloadedTracks: [DownloadedTrack]
    @Query private var allFavorites: [FavoriteRecord]

    init(songs: [DisplayableSong], serverId: UUID, downloadingIds: Set<String> = [], titleColor: Color = .primary, secondaryColor: Color = .secondary, showsAlbum: Bool = true, onTap: @escaping (Int) -> Void, onDownload: ((String) -> Void)? = nil, onRemoveDownload: ((String) -> Void)? = nil, onRemove: ((Int) -> Void)? = nil, onReorder: ((IndexSet, Int) -> Void)? = nil, onContextRemove: ((Int) -> Void)? = nil, onAddToPlaylist: ((DisplayableSong) -> Void)? = nil, rowBackground: Color? = nil) {
        self.songs = songs
        self.downloadingIds = downloadingIds
        self.titleColor = titleColor
        self.secondaryColor = secondaryColor
        self.showsAlbum = showsAlbum
        self.onTap = onTap
        self.onDownload = onDownload
        self.onRemoveDownload = onRemoveDownload
        self.onRemove = onRemove
        self.onReorder = onReorder
        self.onContextRemove = onContextRemove
        self.onAddToPlaylist = onAddToPlaylist
        self.rowBackground = rowBackground
        _downloadedTracks = storedTracksQuery(serverID: serverId, songIDs: songs.map(\.id))
        // The star in this list only depends on this server's song favorites, so
        // other item types and other servers stay out of the observed set.
        let songKind = FavoriteType.song.rawValue
        _allFavorites = Query(
            filter: #Predicate<FavoriteRecord> { record in
                record.serverId == serverId && record.itemType == songKind
            }
        )
    }

    /// A song may appear in a playlist more than once, and its id alone would give
    /// `ForEach` duplicate identities: rows got reused for the wrong song and
    /// delete/move diffs broke. Repeats get a per-song counter suffix, which keeps
    /// identities unique and stable across reorders.
    private struct NumberedRow: Identifiable {
        let id: String
        let position: Int
        let song: DisplayableSong
    }

    private var numberedRows: [NumberedRow] {
        var timesSeen: [String: Int] = [:]
        var rows: [NumberedRow] = []
        rows.reserveCapacity(songs.count)
        for (position, song) in songs.enumerated() {
            let repeatNumber = timesSeen[song.id] ?? 0
            timesSeen[song.id] = repeatNumber + 1
            let rowID = repeatNumber > 0 ? "\(song.id)#\(repeatNumber)" : song.id
            rows.append(NumberedRow(id: rowID, position: position, song: song))
        }
        return rows
    }

    var body: some View {
        let storedIDs = Set(downloadedTracks.map(\.songId))
        let starredIDs = FavoriteRecord.songIDSet(from: allFavorites)
        if let onRemove {
            rowList(storedIDs: storedIDs, starredIDs: starredIDs)
                .onDelete { offsets in
                    // Highest first, so earlier removals don't shift later indices.
                    for offset in offsets.reversed() { onRemove(offset) }
                }
                .onMove { offsets, target in
                    onReorder?(offsets, target)
                }
        } else {
            rowList(storedIDs: storedIDs, starredIDs: starredIDs)
        }
    }

    private func rowList(storedIDs: Set<String>, starredIDs: Set<String>) -> some DynamicViewContent {
        ForEach(numberedRows) { row in
            songRow(row, storedIDs: storedIDs, starredIDs: starredIDs)
                .listRowBackground(rowBackground)
        }
    }

    private func songRow(_ row: NumberedRow, storedIDs: Set<String>, starredIDs: Set<String>) -> some View {
        let songID = row.song.id
        let isStored = storedIDs.contains(songID)
        let inFlight = downloadingIds.contains(songID)
        return SongRow(
            song: row.song.withDownloaded(isStored),
            index: row.position + 1,
            showCoverArt: true,
            isFavorite: starredIDs.contains(songID),
            titleColor: titleColor,
            secondaryColor: secondaryColor,
            onDownload: startDownloadAction(songID: songID, isStored: isStored, inFlight: inFlight),
            onRemoveDownload: removeDownloadAction(songID: songID, isStored: isStored),
            isDownloading: inFlight,
            onRemoveFromPlaylist: removeFromPlaylistAction(position: row.position),
            onAddToPlaylist: onAddToPlaylist,
            onPlay: { onTap(row.position) }
        )
        .contentShape(Rectangle())
        .listRowBackground(Color.clear)
    }

    /// Offered only for a song that is neither stored nor already downloading.
    private func startDownloadAction(songID: String, isStored: Bool, inFlight: Bool) -> (() -> Void)? {
        guard !isStored, !inFlight, let onDownload else { return nil }
        return { onDownload(songID) }
    }

    private func removeDownloadAction(songID: String, isStored: Bool) -> (() -> Void)? {
        guard isStored, let onRemoveDownload else { return nil }
        return { onRemoveDownload(songID) }
    }

    private func removeFromPlaylistAction(position: Int) -> (() -> Void)? {
        guard let onContextRemove else { return nil }
        return { onContextRemove(position) }
    }
}
