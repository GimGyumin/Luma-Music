// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Source control for the Library → Songs list: All Songs / Favorites / Downloads.
///
/// A `Picker` inside the `Menu` gives the native checkmark and selection
/// traits while keeping each option's icon (shares `SongMenuOptionLabel`).
struct SongFilterMenu: View {
    @Binding var filter: SongListFilter

    var body: some View {
        Menu {
            Picker(selection: $filter) {
                ForEach(SongListFilter.allCases, id: \.self) { option in
                    SongMenuOptionLabel(title: option.label, systemImage: option.systemImage)
                        .tag(option)
                }
            } label: {
                Text(accessibilityLabel)
            }
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
                .accessibilityLabel(accessibilityLabel)
        }
    }

    private var accessibilityLabel: String {
        String(localized: "Filter songs: \(filter.label)", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }
}
