// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

struct CrossfadeSettingsSection: View {
    @Environment(\.appContainer) private var container

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: LumaSpacing.s) {
                HStack {
                    Label {
                        Text("Crossfade Duration")
                    } icon: {
                        SettingsIcon(systemImage: "arrow.left.and.right", color: .teal)
                    }
                    Spacer()
                    Text(durationLabel)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .font(.body.weight(.medium))
                        .accessibilityHidden(true)
                }
                Slider(
                    value: Binding(
                        get: { container?.crossfadeSettings.crossfadeDuration ?? TrackTransitionSettings.defaultDuration },
                        set: { seconds in
                            guard let settings = container?.crossfadeSettings, settings.crossfadeDuration != seconds else { return }
                            settings.crossfadeDuration = seconds
                            Task { await container?.playerService.crossfadeSettingsDidChange() }
                        }
                    ),
                    in: TrackTransitionSettings.minDuration...TrackTransitionSettings.maxDuration,
                    step: 0.5
                )
                .accessibilityLabel(Text("Crossfade Duration"))
                .accessibilityValue(Text(durationLabel))
            }

            Toggle(isOn: Binding(
                get: { container?.crossfadeSettings.disableForGapless ?? true },
                set: { preservesAlbums in
                    guard let settings = container?.crossfadeSettings else { return }
                    settings.disableForGapless = preservesAlbums
                    Task { await container?.playerService.crossfadeSettingsDidChange() }
                }
            )) {
                Label {
                    Text("Disable for gapless albums")
                } icon: {
                    SettingsIcon(systemImage: "music.note.list", color: .green)
                }
            }
        } header: {
            SettingsSectionHeader("Crossfade")
        }
    }

    private var durationLabel: String {
        let locale = AppUILanguage.locale
        let format = String(localized: "%.1f s", bundle: AppUILanguage.localizationBundle, locale: locale)
        let seconds = container?.crossfadeSettings.crossfadeDuration ?? TrackTransitionSettings.defaultDuration
        return String(format: format, locale: locale, seconds)
    }
}
