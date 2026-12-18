// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

extension View {
    /// The one confirmation every screen shows before a playlist is deleted, so the playlist list and the
    /// detail views behave the same.
    ///
    /// If some of the playlist's songs are downloaded (`hasDownloads`), the dialog lets the user choose
    /// between keeping those files and removing them as well, like the per-song "Remove from Playlist" /
    /// "Remove Download" pair; otherwise it is a single Delete. `onConfirm` gets `purgeDownloads`: `false`
    /// deletes on the server and leaves the local files in place (they stay playable offline), `true`
    /// also removes the downloads.
    ///
    /// The dialog is hosted through `lumaSystemAlertTint` so Cancel keeps the system label colour.
    func deletePlaylistConfirmation(
        playlistName: String,
        isPresented: Binding<Bool>,
        hasDownloads: Bool,
        onConfirm: @escaping (_ purgeDownloads: Bool) -> Void
    ) -> some View {
        let keepDownloads = { onConfirm(false) }
        let removeDownloads = { onConfirm(true) }
        let explanation: LocalizedStringKey = hasDownloads
            ? "This removes the playlist from your server. You can keep the files downloaded on this device, or remove them too. This cannot be undone."
            : "This permanently deletes the playlist from your server. This action cannot be undone."

        return lumaSystemAlertTint {
            Color.clear.confirmationDialog(
                "Delete \"\(playlistName)\"?",
                isPresented: isPresented,
                titleVisibility: .visible
            ) {
                if hasDownloads {
                    Button("Delete Playlist Only", role: .destructive, action: keepDownloads)
                    Button("Delete Playlist & Downloads", role: .destructive, action: removeDownloads)
                } else {
                    Button("Delete", role: .destructive, action: keepDownloads)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(explanation)
            }
        }
    }
}
