// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// How much of an album or playlist is on this device.
nonisolated enum CollectionDownloadState {
    case notDownloaded, partiallyDownloaded, fullyDownloaded

    init(songs: [DisplayableSong]) {
        let saved = songs.count(where: \.isDownloaded)
        self = if saved == 0 {
            .notDownloaded
        } else {
            saved == songs.count ? .fullyDownloaded : .partiallyDownloaded
        }
    }
}

/// The download entry of an album or playlist menu: start, fetch what is missing, cancel or remove.
struct CollectionDownloadMenuButton: View {
    let songs: [DisplayableSong]
    let isDownloading: Bool
    let removeSymbol: String
    let downloadAll: () async -> Void
    let downloadMissing: () async -> Void
    let cancel: () async -> Void
    let remove: () -> Void

    var body: some View {
        if isDownloading {
            button(String(localized: "Cancel Download", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                   symbol: "xmark.circle", action: cancel)
        } else {
            switch CollectionDownloadState(songs: songs) {
            case .notDownloaded:
                button(downloadTitle, symbol: "arrow.down.circle", action: downloadAll)
                    .disabled(songs.isEmpty)
            case .partiallyDownloaded:
                button(downloadTitle, symbol: "arrow.down.circle.dotted", action: downloadMissing)
            case .fullyDownloaded:
                Button(role: .destructive) {
                    HapticFeedback.heavy.trigger()
                    remove()
                } label: {
                    Label(String(localized: "Remove Download", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                          systemImage: removeSymbol)
                }
            }
        }
    }

    private var downloadTitle: String {
        String(localized: "Download", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }

    private func button(_ title: String, symbol: String, action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: { Label(title, systemImage: symbol) }
    }
}
