// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

struct LoadingStateView: View {
    var message: String? = nil

    var body: some View {
        // Library/recently-added/playlist loading screens intentionally use the
        // page background instead of a spinner or skeleton shapes. The content
        // appears in place once the first payload is ready.
        Color(uiColor: .systemBackground)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#Preview("Spinner") {
    LoadingStateView(message: "Loading albums…")
}
