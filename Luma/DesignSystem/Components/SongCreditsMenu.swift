// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.

import SwiftUI

/// "View Credits" for song menus. Every menu that acts on a single song offers
/// it, using this button and `songCreditsSheet(_:)`.
struct ViewCreditsButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(String(localized: "View Credits", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                  systemImage: "info.circle")
        }
    }
}

extension View {
    /// Presents the credits screen for the song chosen from a menu.
    func songCreditsSheet(_ song: Binding<DisplayableSong?>) -> some View {
        modifier(SongCreditsSheetModifier(song: song))
    }
}

private struct SongCreditsSheetModifier: ViewModifier {
    @Binding var song: DisplayableSong?
    @Environment(\.appContainer) private var container

    func body(content: Content) -> some View {
        content.sheet(item: $song) { song in
            SongInfoSheet(song: song)
                .environment(container?.artworkImageCache)
        }
    }
}
