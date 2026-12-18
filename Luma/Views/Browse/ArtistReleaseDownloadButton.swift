// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftData
import SwiftSonic
import SwiftUI

struct ArtistReleaseDownloadButton: View {
    let albumID: String
    let account: ServerRequestIdentity

    @Environment(\.appContainer) private var container
    @Query private var downloads: [DownloadedAlbum]
    @State private var isSubmitting = false
    @State private var isDownloading = false

    init(albumID: String, account: ServerRequestIdentity) {
        self.albumID = albumID
        self.account = account
        let serverID = account.serverID
        _downloads = Query(filter: #Predicate<DownloadedAlbum> {
            $0.albumId == albumID && $0.serverId == serverID
        })
    }

    private var isComplete: Bool {
        downloads.contains { $0.totalTracksCount > 0 && $0.isComplete }
    }

    var body: some View {
        let isBusy = isSubmitting || isDownloading
        Button {
            Task { await download() }
        } label: {
            Group {
                if isBusy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: isComplete ? "checkmark" : "arrow.down")
                        .font(.body.weight(.medium))
                }
            }
            .foregroundStyle(.primary)
            .frame(width: 36, height: 36)
            .background(.primary.opacity(0.09), in: Circle())
            .frame(width: 44, height: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isComplete ? Text("Downloaded") : isBusy ? Text("Downloading…") : Text("Download"))
        .disabled(isComplete || isBusy || container?.serverState.isOnline != true)
        .task(id: account) {
            guard let service = container?.downloadService else { return }
            for await activity in service.downloadActivity(serverId: account.serverID) {
                guard !Task.isCancelled else { return }
                let active = activity.pendingByAlbum[albumID] != nil
                if isDownloading != active { isDownloading = active }
            }
        }
    }

    private func download() async {
        guard !isSubmitting, !isDownloading, !isComplete, let container,
              container.serverState.requestIsCurrent(account) else { return }
        isSubmitting = true
        defer { isSubmitting = false }
        do {
            let album = try await container.libraryService.album(id: albumID)
            guard container.serverState.requestIsCurrent(account) else { return }
            guard album.song?.isEmpty == false else { throw UserFacingError.downloadFailed }
            try await container.downloadService.download(album: album, serverId: account.serverID)
        } catch {
            if !UserFacingError.isCancellation(error), container.serverState.requestIsCurrent(account) {
                container.toastService.showError(UserFacingError.from(error).displayMessage)
            }
        }
    }
}
