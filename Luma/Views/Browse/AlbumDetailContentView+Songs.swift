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

extension AlbumDetailContentView {
    var isAlbumFavorite: Bool {
        guard let serverId = container?.serverState.activeServer?.id else { return false }
        return favoriteRecordsForAlbum.contains { $0.serverId == serverId }
    }

    var showsMoreByShelf: Bool {
        guard mode == .full, let vm = viewModel, !displaySongs().isEmpty else { return false }
        guard vm.artistId != nil else { return false }
        return !vm.otherAlbumVersions.isEmpty
            || !vm.moreAlbumsByArtist.isEmpty
    }

    var downloadedFallbackTracks: [DisplayableSong] {
        let restored = downloadedAlbumTracks.map { record in DisplayableSong(from: record) }
        return restored.sorted(by: AlbumDetailViewModel.albumTrackOrder)
    }

    func filteredSongs(_ catalogTracks: [DisplayableSong]) -> [DisplayableSong] {
        guard mode == .downloadedOnly else { return catalogTracks }
        let savedSongIDs = Set(downloadedAlbumTracks.lazy.map(\.songId))
        return catalogTracks.filter { savedSongIDs.contains($0.id) }
    }

    func displaySongs() -> [DisplayableSong] {
        let model = viewModel
        if mode == .downloadedOnly {
            guard let model, model.error == nil, !model.songs.isEmpty else { return downloadedFallbackTracks }
            return filteredSongs(model.songs)
        }
        // The catalogue list wins whenever it has tracks. When it has none, because
        // the load failed or a captive proxy / Cloudflare-WARP edge answered with an
        // empty success, the downloaded copy stands in, so a saved album still reads
        // through normal navigation and not only from Downloads.
        if let model, !model.songs.isEmpty { return model.songs }
        let stillFetching = model == nil || model?.isLoading == true
        return isOnline && stillFetching ? [] : downloadedFallbackTracks
    }
}
