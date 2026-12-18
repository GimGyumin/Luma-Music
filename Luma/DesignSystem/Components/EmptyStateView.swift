// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// The app's standard empty / unavailable state for lists and search, built on `ContentUnavailableView`:
/// a symbol and title, an optional explanation, and an optional accent button.
///
/// ```swift
/// EmptyStateView(systemImage: "music.mic", title: "No Artists")
/// EmptyStateView(systemImage: "wifi.slash", title: "You're Offline",
///                subtitle: "Downloaded content is still available.",
///                action: .init(label: "Retry") { Task { await vm.load() } })
/// ```
struct EmptyStateView: View {
    /// A button shown under the description.
    struct Action {
        let label: String
        let handler: () -> Void
    }

    let systemImage: String
    let title: String
    var subtitle: String? = nil
    var action: Action? = nil

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            descriptionText
        } actions: {
            actionButton
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var descriptionText: some View {
        if let subtitle {
            Text(subtitle)
        }
    }

    @ViewBuilder
    private var actionButton: some View {
        if let action {
            Button(action.label, action: action.handler)
                .lumaGlassAction(prominent: true)
        }
    }
}

#Preview("With action") {
    EmptyStateView(
        systemImage: "magnifyingglass",
        title: "No Results",
        subtitle: "Try a different search term.",
        action: EmptyStateView.Action(label: "Clear", handler: {})
    )
}

#Preview("Minimal") {
    EmptyStateView(systemImage: "arrow.down.circle", title: "No Downloads")
        .preferredColorScheme(.dark)
}
