// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

@main
struct LumaWatchApp: App {
    @State private var store = WatchStore.launch()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootScreen()
                .environment(store)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            guard phase == .active else { return }
            Task {
                await store.refresh()
                await store.downloads.resume()
            }
        }
        .backgroundTask(.urlSession(WatchDownloads.sessionIdentifier)) {
            await store.downloads.handleBackgroundEvents()
        }
    }
}
