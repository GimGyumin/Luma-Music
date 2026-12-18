// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// "Download to Apple Watch" in an album or playlist menu; absent without the watch app.
struct WatchDownloadMenuButton: View {
    let order: WatchDownloadOrder

    @Environment(\.appContainer) private var container

    var body: some View {
        if let watch = container?.watchDownloads, watch.canSaveToWatch {
            Button {
                watch.saveToWatch(order)
                container?.toastService.showSuccess("Sent to Apple Watch")
            } label: {
                Label(String(localized: "Download to Apple Watch", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                      systemImage: "applewatch")
            }
        }
    }
}
