// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Shared layout of a flat library row: leading artwork, up to a few lines of text, empty trailing space.
/// The whole row is hit-testable so a `NavigationLink` around it reacts anywhere.
struct LibraryRowLayout<Artwork: View, Lines: View>: View {
    @ViewBuilder let artwork: Artwork
    @ViewBuilder let lines: Lines

    var body: some View {
        HStack(spacing: LumaSpacing.m) {
            artwork
            VStack(alignment: .leading, spacing: 2) { lines }
            Spacer(minLength: 0)
        }
        .padding(.vertical, LumaSpacing.xs)
        .contentShape(Rectangle())
    }
}

extension Text {
    /// First line of a library row.
    func libraryRowTitle() -> some View {
        font(.lumaCellTitle).foregroundStyle(.primary).lineLimit(1)
    }
}
