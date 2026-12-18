// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import SwiftUI

/// "Download" among a song menu's quick actions, beside Favorite.
struct SongDownloadMenuAction: View {
    let song: DisplayableSong
    var isDownloading = false
    /// A page that tracks its own downloads passes its action.
    var action: (() -> Void)? = nil
    @Environment(\.appContainer) private var container

    var body: some View {
        Button {
            if let action { action() } else { download() }
        } label: {
            Label(song.isDownloaded ? "Downloaded" : "Download",
                  systemImage: song.isDownloaded ? "checkmark.circle" : "arrow.down.circle")
        }
        .disabled(song.isDownloaded || isDownloading || container?.serverState.isOnline != true)
    }

    private func download() {
        guard let container, let serverID = container.serverState.activeServer?.id else { return }
        Task {
            do { try await container.downloadService.download(song: song.asSong(), serverId: serverID) }
            catch { container.toastService.showError(UserFacingError.downloadFailed.displayMessage) }
        }
    }
}

/// "Go to Album" and "Go to Artist" for a song.
struct SongGoToMenuItems: View {
    let song: DisplayableSong
    /// Off on the album's own page.
    var showsAlbum = true

    var body: some View {
        if showsAlbum, song.albumId != nil {
            Button { postNavigateToAlbum(track: song) } label: {
                DestinationMenuLabel(
                    title: String(localized: "Go to Album", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                    subtitle: song.shownAlbumName, systemImage: "square.stack")
            }
        }
        if song.artistId != nil {
            Button { postNavigateToArtist(track: song) } label: {
                DestinationMenuLabel(
                    title: String(localized: "Go to Artist", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                    subtitle: song.shownArtist, systemImage: "music.mic")
            }
        }
    }
}

extension View {
    /// A context menu preview is hosted apart from its row, so artwork loading
    /// needs these handed to it again.
    func lumaPreviewEnvironment(_ container: AppContainer?) -> some View {
        environment(\.appContainer, container)
            .environment(container?.artworkImageCache)
    }
}
