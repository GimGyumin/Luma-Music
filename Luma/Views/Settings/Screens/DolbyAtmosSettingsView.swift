// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

enum SettingsOnOffChoice: CaseIterable, SettingsChoiceItem {
    case on, off

    var choiceTitle: String {
        self == .on
            ? String(localized: "On", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
            : String(localized: "Off", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }
}

extension DolbyAtmosMode: SettingsChoiceItem {
    var choiceTitle: String {
        switch self {
        case .automatic: String(localized: "Automatic", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case .on: SettingsOnOffChoice.on.choiceTitle
        case .off: SettingsOnOffChoice.off.choiceTitle
        }
    }
}

struct DolbyAtmosSettingsView: View {
    @Environment(\.appContainer) private var container
    @Bindable var settings: StreamingSettings

    var body: some View {
        Form {
            Section {
                SettingsChoiceRows(
                    items: DolbyAtmosMode.allCases,
                    selection: Binding(
                        get: { settings.dolbyAtmosMode },
                        set: { choice in
                            guard settings.dolbyAtmosMode != choice else { return }
                            settings.dolbyAtmosMode = choice
                            Task { await container?.playerService.playbackVariantSettingsDidChange() }
                        }
                    )
                )
            } footer: {
                SettingsSectionFooter("Automatic uses spatial audio for Dolby Atmos and multichannel songs on supported devices. Stereo songs play in stereo. On prefers a matching Dolby Atmos version from your server on any output. Changes apply to the next song.")
            }
            Section {
                Toggle("Allow Dolby Atmos over Cellular", isOn: $settings.allowDolbyAtmosOverCellular)
                    .onChange(of: settings.allowDolbyAtmosOverCellular) { _, _ in
                        Task { await container?.playerService.playbackVariantSettingsDidChange() }
                    }
            } footer: {
                SettingsSectionFooter("When disabled, cellular playback uses the original song instead of a Dolby Atmos alternative. Dolby-only songs require Wi-Fi or a downloaded original. Changes apply to the next song.")
            }
        }
        .modifier(SettingsSubpageStyle())
        .navigationTitle("Dolby Atmos")
        .listStyle(.insetGrouped)
        .navigationBarTitleDisplayMode(.inline)
    }
}
