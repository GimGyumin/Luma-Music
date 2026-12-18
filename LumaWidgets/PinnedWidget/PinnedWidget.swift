// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import WidgetKit
import SwiftUI

/// Home Screen widget that opens the albums, playlists and artists pinned in the app.
struct PinnedWidget: Widget {
    let kind = WidgetKind.pinned

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: PinnedProvider()) {
            PinnedWidgetView(entry: $0)
        }
        .configurationDisplayName(galleryName)
        .description(galleryDescription)
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }

    /// Name shown in the widget gallery.
    private var galleryName: Text {
        Text(WidgetChrome.text(korean: "고정", english: "Pinned"))
    }

    /// One-line summary shown under the name in the widget gallery.
    private var galleryDescription: Text {
        Text(WidgetChrome.text(
            korean: "고정한 항목에 빠르게 접근합니다.",
            english: "Quick access to the albums, playlists and artists you've pinned."
        ))
    }
}
