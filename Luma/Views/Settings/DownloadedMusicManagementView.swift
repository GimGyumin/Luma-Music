// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.

import SwiftData
import SwiftUI

/// Apple Music–style storage browser for permanent offline downloads.
///
/// SwiftData content cannot be rendered by a static settings plist, so this screen lives in
/// Luma's Storage settings while preserving the same All Songs → Artist → Album hierarchy.
struct DownloadedMusicManagementView: View {
    @Environment(\.appContainer) private var container
    @Query private var downloadedTracks: [DownloadedTrack]
    @Query private var cachedTracks: [CachedTrack]

    private static let emptyStateSymbol = "arrow.down.circle"

    private var tracks: [ManagedDownloadTrack] {
        ManagedDownloadLibrary.merged(downloaded: downloadedTracks, cached: cachedTracks)
    }

    var body: some View {
        let library = tracks
        Group {
            if library.isEmpty {
                emptyState
            } else {
                libraryList(library)
            }
        }
        .navigationTitle(String(localized: "Downloaded Music", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !library.isEmpty { EditButton() }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView(
            String(localized: "No Downloaded Music", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
            systemImage: Self.emptyStateSymbol,
            description: Text(String(localized: "Music downloaded for offline listening will appear here.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        )
    }

    private func libraryList(_ library: [ManagedDownloadTrack]) -> some View {
        let librarySize = ManagedDownloadLibrary.byteTotal(of: library)
        let artistGroups = ManagedDownloadLibrary.artists(from: library)
        return List {
            Section {
                ForEach([DownloadedMusicSummary.allSongs]) { _ in
                    NavigationLink {
                        DownloadedSongsManagementView(
                            title: String(localized: "All Songs", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                            trackIDs: nil
                        )
                    } label: {
                        DownloadedMusicSimpleRow(
                            title: String(localized: "All Songs", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                            byteCount: librarySize
                        )
                    }
                }
                .onDelete { _ in discardManagedTracks(library, from: container) }
            } header: {
                DownloadedMusicSectionHeader(
                    title: String(localized: "Music", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                    byteCount: librarySize
                )
            }

            Section {
                ForEach(artistGroups) { group in
                    NavigationLink {
                        DownloadedArtistManagementView(artistID: group.id, title: group.name)
                    } label: {
                        DownloadedMusicArtworkRow(
                            coverArtId: group.coverArtId,
                            fallbackId: group.id,
                            circular: true,
                            title: group.name,
                            subtitle: group.summary,
                            byteCount: group.byteCount
                        )
                    }
                }
                .onDelete { offsets in
                    let doomed = artistGroups.elements(at: offsets).flatMap(\.tracks)
                    discardManagedTracks(doomed, from: container)
                }
            } header: {
                DownloadedMusicSectionHeader(
                    title: String(localized: "Artists", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                    byteCount: librarySize
                )
            }
        }
        .listStyle(.insetGrouped)
        .modifier(SettingsSubpageStyle())
    }
}

/// Deletes each track from the store that holds it: cached copies are invalidated in the
/// streaming cache, permanent downloads are removed through the download service.
@MainActor
private func discardManagedTracks(_ doomed: [ManagedDownloadTrack], from container: AppContainer?) {
    guard let container else { return }
    let downloads = container.downloadService
    let streamingCache = container.cacheService
    Task {
        for entry in doomed {
            guard entry.isCached else {
                try? await downloads.remove(songId: entry.songID, serverId: entry.serverId)
                continue
            }
            await streamingCache.invalidate(songId: entry.songID, serverId: entry.serverId)
        }
    }
}

/// Shared list chrome for the drill-down screens: inset list, subpage style, inline title, Edit button.
private struct ManagedStorageListChrome: ViewModifier {
    let screenTitle: String

    func body(content: Content) -> some View {
        content
            .listStyle(.insetGrouped)
            .modifier(SettingsSubpageStyle())
            .navigationTitle(screenTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { EditButton() }
    }
}

private struct DownloadedArtistManagementView: View {
    @Environment(\.appContainer) private var container
    @Query private var downloadedTracks: [DownloadedTrack]
    @Query private var cachedTracks: [CachedTrack]
    let artistID: String
    let title: String

    private var tracks: [ManagedDownloadTrack] {
        ManagedDownloadLibrary.merged(downloaded: downloadedTracks, cached: cachedTracks)
            .filter { ManagedDownloadLibrary.artistKey($0) == artistID }
    }

    var body: some View {
        let artistTracks = tracks
        let albumGroups = ManagedDownloadLibrary.albums(from: artistTracks)
        List {
            Section {
                ForEach(albumGroups) { record in
                    let displayName = LocalizedTitles.shared.item(record.tracks.first?.albumID, record.name)
                    NavigationLink {
                        DownloadedSongsManagementView(
                            title: displayName,
                            trackIDs: Set(record.tracks.map(\.id))
                        )
                    } label: {
                        DownloadedMusicArtworkRow(
                            coverArtId: record.coverArtId,
                            fallbackId: record.id,
                            circular: false,
                            title: displayName,
                            subtitle: LumaCountLabel.songs(record.tracks.count),
                            byteCount: record.byteCount
                        )
                    }
                }
                .onDelete { offsets in
                    discardManagedTracks(albumGroups.elements(at: offsets).flatMap(\.tracks), from: container)
                }
            } header: {
                DownloadedMusicSectionHeader(
                    title: String(localized: "Albums", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                    byteCount: ManagedDownloadLibrary.byteTotal(of: artistTracks)
                )
            }
        }
        .modifier(ManagedStorageListChrome(screenTitle: title))
    }
}

private struct DownloadedSongsManagementView: View {
    @Environment(\.appContainer) private var container
    @Query private var downloadedTracks: [DownloadedTrack]
    @Query private var cachedTracks: [CachedTrack]
    let title: String
    let trackIDs: Set<String>?

    private var tracks: [ManagedDownloadTrack] {
        let everything = ManagedDownloadLibrary.merged(downloaded: downloadedTracks, cached: cachedTracks)
        guard let trackIDs else { return everything }
        return everything.filter { trackIDs.contains($0.id) }
    }

    var body: some View {
        let visibleTracks = tracks
        List {
            Section {
                ForEach(visibleTracks) { song in
                    DownloadedMusicArtworkRow(
                        coverArtId: song.coverArtId,
                        fallbackId: song.songID,
                        circular: false,
                        title: LocalizedTitles.shared.song(song.songID, song.title),
                        subtitle: LocalizedTitles.shared.artist(song.artistName),
                        byteCount: song.fileSize,
                        showsChevron: false,
                        badge: cachedBadge(for: song)
                    )
                }
                .onDelete { offsets in
                    discardManagedTracks(visibleTracks.elements(at: offsets), from: container)
                }
            } header: {
                DownloadedMusicSectionHeader(
                    title: String(localized: "Songs", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                    byteCount: ManagedDownloadLibrary.byteTotal(of: visibleTracks)
                )
            }
        }
        .modifier(ManagedStorageListChrome(screenTitle: title))
    }

    private func cachedBadge(for song: ManagedDownloadTrack) -> String? {
        guard song.isCached else { return nil }
        return String(localized: "Cached", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }
}

private struct DownloadedMusicSectionHeader: View {
    let title: String
    let byteCount: Int64

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Text(ManagedDownloadLibrary.formatted(byteCount))
        }
        .textCase(nil)
    }
}

private struct DownloadedMusicSimpleRow: View {
    let title: String
    let byteCount: Int64

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Text(ManagedDownloadLibrary.formatted(byteCount))
                .foregroundStyle(.secondary)
        }
        .font(.body)
        .padding(.vertical, 5)
    }
}

private struct DownloadedMusicArtworkRow: View {
    let coverArtId: String?
    let fallbackId: String
    let circular: Bool
    let title: String
    let subtitle: String?
    let byteCount: Int64
    var showsChevron = true
    var badge: String? = nil

    private static let thumbnailSide: CGFloat = 48
    private static let itemSpacing: CGFloat = 12
    private static let trailingGap: CGFloat = 8

    var body: some View {
        HStack(spacing: Self.itemSpacing) {
            CoverArtCard(id: coverArtId ?? fallbackId, size: Self.thumbnailSide, cornerRadius: circular ? 24 : 6)
            labels
            Spacer(minLength: Self.trailingGap)
            trailingDetails
        }
        .padding(.vertical, 2)
    }

    /// The subtitle only when there is something to show.
    private var shownSubtitle: String? {
        guard let subtitle, !subtitle.isEmpty else { return nil }
        return subtitle
    }

    private var labels: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .foregroundStyle(.primary)
                .lineLimit(1)
            if let shownSubtitle {
                Text(shownSubtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private var trailingDetails: some View {
        if let badge {
            Text(badge)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(EdgeInsets(top: 2, leading: 6, bottom: 2, trailing: 6))
                .background(.quaternary, in: Capsule())
        }
        Text(ManagedDownloadLibrary.formatted(byteCount))
            .foregroundStyle(.secondary)
            .lineLimit(1)
        if showsChevron {
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
    }
}

nonisolated private enum DownloadedMusicSummary: String, Identifiable {
    case allSongs
    var id: String { rawValue }
}

nonisolated private struct ManagedDownloadTrack: Identifiable, Hashable {
    let songID: String
    let serverId: UUID
    let albumID: String?
    let title: String
    let artistName: String
    let artistID: String?
    let albumName: String
    let trackPosition: Int?
    let coverArtId: String?
    let fileSize: Int64
    let isCached: Bool

    var id: String { "\(serverId.uuidString):\(songID)" }

    init(_ track: DownloadedTrack) {
        self.init(
            songID: track.songId,
            serverId: track.serverId,
            albumID: track.albumId,
            title: track.title,
            rawArtist: track.artist,
            artistID: track.artistId,
            rawAlbum: track.album,
            trackPosition: track.trackNumber,
            coverArtId: track.coverArtId,
            fileSize: track.fileSize,
            isCached: false
        )
    }

    init(_ track: CachedTrack) {
        self.init(
            songID: track.songId,
            serverId: track.serverId,
            albumID: track.albumId,
            title: Self.trimmedText(track.title) ?? track.songId,
            rawArtist: track.artist,
            artistID: track.artistId,
            rawAlbum: track.album,
            trackPosition: track.trackNumber,
            coverArtId: track.coverArtId,
            fileSize: track.fileSize,
            isCached: true
        )
    }

    private init(
        songID: String,
        serverId: UUID,
        albumID: String?,
        title: String,
        rawArtist: String?,
        artistID: String?,
        rawAlbum: String?,
        trackPosition: Int?,
        coverArtId: String?,
        fileSize: Int64,
        isCached: Bool
    ) {
        self.songID = songID
        self.serverId = serverId
        self.albumID = albumID
        self.title = title
        self.artistName = Self.trimmedText(rawArtist)
            ?? String(localized: "Unknown Artist", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        self.artistID = artistID
        self.albumName = Self.trimmedText(rawAlbum)
            ?? String(localized: "Unknown Album", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        self.trackPosition = trackPosition
        self.coverArtId = coverArtId
        self.fileSize = fileSize
        self.isCached = isCached
    }

    /// Whitespace-trimmed text, or nil when nothing is left.
    private static func trimmedText(_ raw: String?) -> String? {
        raw?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }

    /// Artist, then album, then track number (unnumbered last), then title.
    static func areInDefaultOrder(_ lhs: Self, _ rhs: Self) -> Bool {
        for (left, right) in [(lhs.artistName, rhs.artistName), (lhs.albumName, rhs.albumName)] {
            let comparison = left.localizedStandardCompare(right)
            if comparison != .orderedSame { return comparison == .orderedAscending }
        }
        if lhs.trackPosition != rhs.trackPosition {
            return (lhs.trackPosition ?? .max) < (rhs.trackPosition ?? .max)
        }
        return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
    }
}

nonisolated private struct ManagedDownloadAlbum: Identifiable {
    let id: String
    let name: String
    let coverArtId: String?
    let tracks: [ManagedDownloadTrack]
    var byteCount: Int64 { ManagedDownloadLibrary.byteTotal(of: tracks) }
}

nonisolated private struct ManagedDownloadArtist: Identifiable {
    let id: String
    let name: String
    let coverArtId: String?
    let tracks: [ManagedDownloadTrack]
    /// The single album's name, or an album count when there are several.
    let summary: String
    var byteCount: Int64 { ManagedDownloadLibrary.byteTotal(of: tracks) }
}

nonisolated private enum ManagedDownloadLibrary {
    /// Downloaded entries win over a cached copy of the same song; cached-only
    /// tracks are appended so the Downloads surfaces reflect everything that is
    /// actually playable from local storage.
    static func merged(downloaded: [DownloadedTrack], cached: [CachedTrack]) -> [ManagedDownloadTrack] {
        let permanent = downloaded.map { ManagedDownloadTrack($0) }
        let permanentIDs = Set(permanent.map(\.id))
        let cachedOnly = cached
            .map { ManagedDownloadTrack($0) }
            .filter { !permanentIDs.contains($0.id) }
        return (permanent + cachedOnly).sorted { ManagedDownloadTrack.areInDefaultOrder($0, $1) }
    }

    static func artists(from tracks: [ManagedDownloadTrack]) -> [ManagedDownloadArtist] {
        let grouped = Dictionary(grouping: tracks) { artistKey($0) }
        let entries = grouped.map { key, members in
            let memberAlbums = albums(from: members)
            let summary = memberAlbums.count == 1
                ? (memberAlbums.first?.name ?? "")
                : LumaCountLabel.albums(memberAlbums.count)
            return ManagedDownloadArtist(
                id: key,
                name: members.first?.artistName ?? "",
                coverArtId: members.compactMap(\.coverArtId).first,
                tracks: members,
                summary: summary
            )
        }
        return entries.sorted { precedesByName($0.name, $1.name) }
    }

    static func albums(from tracks: [ManagedDownloadTrack]) -> [ManagedDownloadAlbum] {
        let grouped = Dictionary(grouping: tracks) { albumKey($0) }
        let entries = grouped.map { key, members in
            ManagedDownloadAlbum(
                id: key,
                name: members.first?.albumName ?? "",
                coverArtId: members.compactMap(\.coverArtId).first,
                tracks: members.sorted { ManagedDownloadTrack.areInDefaultOrder($0, $1) }
            )
        }
        return entries.sorted { precedesByName($0.name, $1.name) }
    }

    static func byteTotal(of tracks: [ManagedDownloadTrack]) -> Int64 {
        tracks.reduce(into: Int64(0)) { total, track in total += track.fileSize }
    }

    static func formatted(_ byteCount: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: byteCount, countStyle: .file)
    }

    static func artistKey(_ track: ManagedDownloadTrack) -> String {
        scopedKey(track, identity: track.artistID?.nilIfEmpty ?? track.artistName.lowercased())
    }

    private static func albumKey(_ track: ManagedDownloadTrack) -> String {
        scopedKey(track, identity: track.albumID?.nilIfEmpty ?? track.albumName.lowercased())
    }

    /// Groups are per server, so the same artist or album id on two servers never merges.
    private static func scopedKey(_ track: ManagedDownloadTrack, identity: String) -> String {
        "\(track.serverId.uuidString):\(identity)"
    }

    private static func precedesByName(_ lhs: String, _ rhs: String) -> Bool {
        lhs.localizedCaseInsensitiveCompare(rhs) == .orderedAscending
    }
}

private extension Array {
    /// The elements at `offsets`, skipping any offset that is out of range.
    nonisolated func elements(at offsets: IndexSet) -> [Element] {
        offsets.compactMap { indices.contains($0) ? self[$0] : nil }
    }
}

extension String {
    /// `nil` for an empty string, so a fallback can be chained with `??`.
    fileprivate nonisolated var nilIfEmpty: String? { isEmpty ? nil : self }
}
