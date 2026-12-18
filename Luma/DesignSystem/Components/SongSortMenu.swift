// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// The sort menu of Library → Songs. `sort` is the caller's persisted `@AppStorage("luma.songSort")` value,
/// the same pattern as `AlbumSortMenu` and `ArtistSortMenu`.
///
/// The options live in a `Picker` inside the `Menu`, so the system draws the checkmark and reports the
/// selected state to VoiceOver. Each option's second `Text` shows as the menu item's subtitle ("A–Z").
struct SongSortMenu: View {
    @Binding var sort: SongSort
    /// The Songs screen places this next to the filter control, so the label is icon-only by default.
    var iconOnly: Bool = true

    private static let sortSymbol = "arrow.up.arrow.down"

    var body: some View {
        Menu {
            sortPicker
        } label: {
            menuLabel
        }
    }

    private var sortPicker: some View {
        Picker(selection: $sort) {
            ForEach(SongSort.allCases, id: \.self) { option in
                SongMenuOptionLabel(title: option.label, subtitle: option.subtitle, systemImage: option.systemImage)
                    .tag(option)
            }
        } label: {
            Text(spokenSummary)
        }
    }

    @ViewBuilder
    private var menuLabel: some View {
        if iconOnly {
            Image(systemName: Self.sortSymbol)
                .accessibilityLabel(spokenSummary)
        } else {
            Label(sort.label, systemImage: Self.sortSymbol)
        }
    }

    /// "Sort songs: <current order>", localized in the app's chosen UI language.
    private var spokenSummary: String {
        String(
            localized: "Sort songs: \(sort.label)",
            bundle: AppUILanguage.localizationBundle,
            locale: AppUILanguage.locale
        )
    }
}

/// Option label shared by `SongSortMenu` and `SongFilterMenu`. Only title,
/// optional subtitle and icon: the menu owns the checkmark.
struct SongMenuOptionLabel: View {
    let title: String
    var subtitle: String? = nil
    let systemImage: String

    var body: some View {
        Label {
            Text(title)
            if let subtitle {
                Text(subtitle)
            }
        } icon: {
            Image(systemName: systemImage)
        }
    }
}
