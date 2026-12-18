// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import WidgetKit
import SwiftUI

/// Same card as Recently Played; both read one snapshot.
struct NowPlayingWidget: Widget {
    let kind = WidgetKind.nowPlaying

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: RecentProvider()) { entry in
            PlaybackWidgetView(entry: entry)
        }
        .configurationDisplayName(Text(WidgetChrome.nowPlaying))
        .description(Text(WidgetChrome.text(
            korean: "지금 재생 중인 음악을 확인하고 재생을 제어합니다.",
            english: "See what's playing in Luma and control playback."
        )))
        .supportedFamilies(PlaybackWidgetView.families)
        .contentMarginsDisabled()
    }
}
