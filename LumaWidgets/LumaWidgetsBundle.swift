// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import WidgetKit
import SwiftUI

/// Entry point of the widget extension: registers the Home Screen widgets and the Live Activities.
/// Keep the existing order when adding entries.
@main
struct LumaWidgetsBundle: WidgetBundle {
    var body: some Widget {
        // Home Screen widgets
        NowPlayingWidget()
        RecentWidget()
        RecommendationsWidget()
        PinnedWidget()
        // Live Activities
        LibraryPreparationLiveActivity()
        QuickConnectLiveActivity()
    }
}
