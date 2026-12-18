// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import WatchKit

/// The system's Now Playing, which carries the cover, the transport and the Digital Crown's
/// volume for whatever Luma plays, on the iPhone or on the watch. Luma's own actions are behind
/// the AirPlay button.
struct NowPlayingScreen: View {
    @Environment(WatchStore.self) private var store
    /// The system's page takes the crown when it appears and does not ask for it again after a
    /// sheet, so it is made anew.
    @State private var appearance = 0

    var body: some View {
        @Bindable var store = store
        NowPlayingView()
            .id(appearance)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        store.isShowingOptions = true
                    } label: {
                        Image(systemName: "airplayaudio")
                    }
                    .accessibilityLabel(Text("AirPlay"))
                }
            }
            .sheet(isPresented: $store.isShowingOptions, onDismiss: { appearance += 1 }) {
                PlayerOptionsScreen()
                    .environment(store)
            }
    }
}
