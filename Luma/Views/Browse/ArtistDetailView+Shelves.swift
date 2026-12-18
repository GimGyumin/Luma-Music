// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic
import SwiftData
import AppIntents
import OSLog
import UIKit

extension ArtistDetailView {
    var featuringSongs: [DisplayableSong] {
        let owned = Set((artistModel?.artist?.album ?? []).map(\.id))
        return (artistLibrary?.featuring ?? []).filter { $0.albumId.map(owned.contains) != true }
    }

    var featuringSection: some View {
        VStack(alignment: .leading, spacing: LumaSpacing.s) {
            Button { catalogSheet = .featuring } label: { artistShelfButtonLabel("Featuring") }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isHeader)
            featuringRows(limit: 5)
                .padding(.horizontal, shelfInset)
        }
    }

    func featuringRows(limit: Int?) -> some View {
        let songs = featuringSongs
        return LazyVStack(spacing: 0) {
            ForEach(Array(songs.prefix(limit ?? songs.count).enumerated()), id: \.element.id) { index, song in
                SongRow(song: song, index: index + 1, showCoverArt: true, showArtist: true,
                        titleColor: heroInk, secondaryColor: heroSecondaryInk,
                        coverPlaceholderTint: artworkPlaceholderTint,
                        onPlay: { Task { try? await container?.playerService.play(tracks: songs, startIndex: index) } })
            }
        }
    }

    var albumsSections: some View {
        Group {
            catalogShelf(.albums, local: .albums)
            catalogShelf(.singles, local: .singles)
            catalogShelf(.compilations, local: .compilations)
            let live = localAlbums(in: .live)
            if !live.isEmpty {
                VStack(alignment: .leading, spacing: LumaSpacing.s) {
                    shelfHeading(ArtistAlbumCategorizer.Section.live.rawValue)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: LumaSpacing.m) {
                            ForEach(live) { album in localReleaseTile(album, side: 156, source: "artist-live") }
                        }
                        .padding(.horizontal, shelfInset)
                    }
                }
            }
        }
    }

    @ViewBuilder
    var iPadCatalogShelves: some View {
        let albums = localAlbums(in: .albums)
        let singles = localAlbums(in: .singles)
        let compilations = localAlbums(in: .compilations)
        let live = localAlbums(in: .live)
        var seen = Set<String>()
        let curated = (applePortrait?.shelves[.essentials] ?? [])
            .compactMap { localAlbum(for: $0, titleOnly: true) }
            .filter { seen.insert($0.id).inserted }
        let essentials = curated.isEmpty
            ? Array(albums.sorted { ($0.playCount ?? 0) > ($1.playCount ?? 0) }.prefix(3))
            : curated
        if ![essentials, albums, singles, compilations, live].allSatisfy(\.isEmpty) {
            ArtistIPadCatalogShelves(essentials: essentials, albums: albums, singles: singles,
                                    compilations: compilations, live: live,
                                    placeholderTint: artworkPlaceholderTint)
        }
    }

    private func localAlbums(in section: ArtistAlbumCategorizer.Section) -> [AlbumID3] {
        artistModel?.albumSections.first { $0.0 == section }?.1 ?? []
    }

    func localAlbum(for item: AppleArtworkCatalogEntry.ArtistCatalogItem, titleOnly: Bool = false) -> AlbumID3? {
        localAlbum(named: item.title, year: item.year, titleOnly: titleOnly)
    }

    func localAlbum(named name: String, year: Int?, titleOnly: Bool = false) -> AlbumID3? {
        let profile = artistModel?.artist ?? artist
        let owned = profile.album ?? []
        let ownedIDs = Set(owned.map(\.id))
        let title = AppleAlbumMatch.titleWithoutMasteringLabel(name)
        let normalize = AppleMusicArtworkProvider.normalize
        let artistName = normalize(profile.name)
        var seen = Set<String>()
        let candidates = (owned + (artistLibrary?.albums ?? [])).filter {
            AppleAlbumMatch.titleWithoutMasteringLabel($0.name) == title && seen.insert($0.id).inserted
        }
        let credited = candidates.filter {
            ownedIDs.contains($0.id) || $0.artistId == profile.id
                || $0.artists?.contains(where: { $0.id == profile.id }) == true
                || [$0.artist, $0.displayArtist].compactMap { $0 }.contains { normalize($0) == artistName }
        }
        let pool = credited.isEmpty && titleOnly && candidates.count == 1 ? candidates : credited
        let exactTitle = pool.filter { normalize($0.name) == normalize(name) }
        let editions = exactTitle.isEmpty ? pool : exactTitle
        if let year, !titleOnly,
           let dated = editions.first(where: {
               [$0.year, ReleaseDateFormatting.yearOnly(from: $0.originalReleaseDate),
                ReleaseDateFormatting.yearOnly(from: $0.releaseDate)].contains(year)
           }) { return dated }
        return editions.first
    }

    @ViewBuilder
    func catalogShelf(_ shelf: AppleArtworkCatalogEntry.ArtistShelf,
                              local section: ArtistAlbumCategorizer.Section? = nil) -> some View {
        let items = applePortrait?.shelves[shelf] ?? []
        let matches = items.compactMap { localAlbum(for: $0, titleOnly: shelf == .essentials) }
        let fallback = section.map(localAlbums(in:)) ?? []
        var seen = Set<String>()
        let ordered = (matches + fallback).filter { seen.insert($0.id).inserted }
        if !ordered.isEmpty {
            VStack(alignment: .leading, spacing: LumaSpacing.s) {
                shelfHeading(shelfTitle(shelf))
                if shelf == .essentials {
                    VStack(spacing: LumaSpacing.s) {
                        ForEach(ordered) { album in
                            artistAlbumLink(album, source: shelf.rawValue) {
                                HStack(spacing: LumaSpacing.m) {
                                    CoverArtView(id: album.coverArt ?? album.id, size: 264, tier: .thumb, contentMode: .fit,
                                                 placeholderTint: artworkPlaceholderTint)
                                        .frame(width: 88, height: 88)
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                    releaseLabels(album.shownName, subtitle: album.year.map(ReleaseDateFormatting.yearLabel), lines: 2)
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right").foregroundStyle(heroSecondaryInk)
                                }
                                .contentShape(Rectangle())
                            }
                        }
                    }
                    .padding(.horizontal, LumaSpacing.l)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: LumaSpacing.m) {
                            ForEach(ordered) { album in
                                localReleaseTile(album, side: 168, source: shelf.rawValue)
                            }
                        }
                        .padding(.horizontal, shelfInset)
                    }
                }
            }
        }
    }

    func artistShelfButtonLabel(_ title: String.LocalizationValue) -> some View {
        HStack(spacing: LumaSpacing.xs) {
            Text(String(localized: title, bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                .font(.lumaSectionTitle)
                .foregroundStyle(heroInk)
            Image(systemName: "chevron.right")
                .font(.lumaCaption.weight(.semibold))
                .foregroundStyle(heroSecondaryInk)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, shelfInset)
    }

    private func shelfTitle(_ shelf: AppleArtworkCatalogEntry.ArtistShelf) -> String {
        switch shelf {
        case .essentials: "Essential Albums"
        case .albums: "Albums"
        case .singles: "Singles & EPs"
        case .videos: "Music Videos"
        case .playlists: "Artist Playlists"
        case .compilations: "Compilations"
        case .featuring: "Featuring"
        }
    }

    func catalogLatestRelease(_ item: AppleArtworkCatalogEntry.ArtistCatalogItem, album: AlbumID3) -> some View {
        let details = item.subtitle.flatMap { $0.split(separator: " ").first.flatMap { Int($0) } }
        return artistAlbumLink(album, source: "artist-latest") {
            HStack(spacing: LumaSpacing.m) {
                catalogCover(item.artwork, size: 94)
                VStack(alignment: .leading, spacing: LumaSpacing.xs) {
                    if let headline = item.headline {
                        Text(catalogReleaseDate(headline)).font(.lumaCaption).foregroundStyle(heroSecondaryInk)
                    }
                    releaseLabels(item.title, subtitle: details.map(LumaCountLabel.songs) ?? item.subtitle, lines: 2)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(heroSecondaryInk)
            }
            .padding(LumaSpacing.m)
            .background(heroInk.opacity(0.08), in: RoundedRectangle(cornerRadius: 20))
            .contentShape(RoundedRectangle(cornerRadius: 20))
        }
        .padding(.horizontal, LumaSpacing.l)
    }

    func catalogReleaseDate(_ value: String) -> String {
        Self.catalogDateParser.date(from: value)?.formatted(.dateTime.year().month(.wide).day().locale(AppUILanguage.locale)) ?? value
    }

    func artistAlbumLink<Label: View>(_ album: AlbumID3, source: String,
                                                   @ViewBuilder label: () -> Label) -> some View {
        let content = label()
        return AlbumNavigationLink(album: album, namespace: releaseZoomNamespace, sourceContext: "catalog-\(source)") { id, namespace in
            content.lumaMatchedTransitionSource(id: id, in: namespace)
        }
        .buttonStyle(.plain)
        .albumLongPressMenu(album)
    }

    func catalogCover(_ url: URL?, size: CGFloat) -> some View {
        ExternalCoverView(url: url) { Rectangle().fill(artworkPlaceholderTint) }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size > 70 ? 10 : 5))
            .accessibilityHidden(true)
    }

    func releaseLabels(_ title: String, subtitle detail: String?, lines: Int = 1) -> some View {
        VStack(alignment: .leading, spacing: LumaSpacing.xs) {
            Text(title).font(.lumaCellTitle).foregroundStyle(heroInk).lineLimit(lines)
            if let detail {
                Text(detail).font(.lumaCaption).foregroundStyle(heroSecondaryInk).lineLimit(2)
            }
        }
    }

    private func localReleaseTile(_ album: AlbumID3, side: CGFloat, source: String) -> some View {
        AlbumNavigationLink(album: album, namespace: releaseZoomNamespace, sourceContext: source) { id, namespace in
            VStack(alignment: .leading, spacing: LumaSpacing.xs) {
                CoverArtView(id: album.coverArt ?? album.id, size: 480, tier: .thumb, contentMode: .fit,
                             placeholderTint: artworkPlaceholderTint)
                    .frame(width: side, height: side)
                    .lumaMatchedTransitionSource(id: id, in: namespace)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                let year = ReleaseDateFormatting.yearOnly(from: album.releaseDate ?? album.originalReleaseDate) ?? album.year
                releaseLabels(album.shownName, subtitle: year.map(ReleaseDateFormatting.yearLabel))
            }
            .frame(width: side, alignment: .leading)
        }
        .buttonStyle(.plain)
        .albumLongPressMenu(album)
    }

    /// Shuffles every track by the artist. The play button shows progress meanwhile.
    func playEntireCatalog() async {
        guard let services = container else { return }
        artistModel?.isPlayLoading = true
        defer { artistModel?.isPlayLoading = false }
        let failureMessage: String
        do {
            let everyTrack = try await services.libraryService.fetchAllTracks(forArtistID: artist.id)
            try await services.playerService.play(tracks: everyTrack.shuffled(), startIndex: 0)
            return
        } catch LumaError.artistTracksUnavailable {
            failureMessage = "Couldn’t load artist tracks. Check the connection and try again."
        } catch {
            failureMessage = "Couldn’t start playback. Try again."
        }
        services.toastService.showError(failureMessage)
    }
}
