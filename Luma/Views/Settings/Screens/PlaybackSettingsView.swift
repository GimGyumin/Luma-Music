// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

extension TrackTransitionMode: SettingsChoiceItem {
    var choiceTitle: String {
        switch self {
        case .off: String(localized: "Off", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case .gapless: String(localized: "Gapless", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case .crossfade: String(localized: "Crossfade", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case .autoMix: String(localized: "AutoMix", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        }
    }

    var choiceSubtitle: String? {
        switch self {
        case .off:
            String(localized: "Play tracks with standard transitions.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case .gapless:
            String(localized: "Play consecutive tracks seamlessly.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case .crossfade:
            String(localized: "Blend two tracks over a set duration.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case .autoMix:
            String(localized: "Analyze tempo, rhythm, key, loudness, and structure to choose when and how to blend.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        }
    }
}

/// Song transitions and optional playback feedback.
struct PlaybackSettingsView: View {
    @Environment(\.appContainer) private var container
    @ObservedObject private var appleMusic = AppleMusicSettings.shared

    @ObservedObject private var musicHaptics = MusicHapticsController.shared
    @State private var showHapticsInstructions = false

    private var transitions: TrackTransitionSettings? { container?.crossfadeSettings }

    var body: some View {
        Form {
            playbackSection
            if transitions?.mode == .crossfade {
                CrossfadeSettingsSection()
            }
            LegacyPlaybackSessionSection()
            hapticsSection
        }
        .formStyle(.grouped)
        .modifier(SettingsSubpageStyle())
        .navigationTitle(Text("Song Transitions"))
        .navigationBarTitleDisplayMode(.inline)
        .alert("Music Haptics", isPresented: $showHapticsInstructions) {
            Button("OK") {}
        } message: {
            Text("Open the Settings app, then choose Accessibility > Music Haptics to turn it on.")
        }
        .onChange(of: appleMusic.musicHapticsEnabled, initial: true) { _, _ in
            musicHaptics.refresh()
        }
    }

    // MARK: - 재생

    private var playbackSection: some View {
        Section {
            SettingsChoiceRows(
                items: TrackTransitionMode.allCases,
                selection: Binding(
                    get: { transitions?.mode ?? TrackTransitionSettings.defaultMode },
                    set: { mode in
                        guard let transitions, transitions.mode != mode else { return }
                        transitions.mode = mode
                        Task { await container?.playerService.crossfadeSettingsDidChange() }
                    }
                )
            )
            .disabled(transitions == nil)
        } header: {
            SettingsSectionHeader("Song Transitions")
        } footer: {
            if container?.streamingSettings.blocksTrackBlending == true, transitions?.mode.overlapsTracks == true {
                SettingsSectionFooter("AutoMix and Crossfade aren’t available while Hi-Res Lossless is on. To use them, change Audio Quality from Hi-Res Lossless.")
            } else if transitions?.mode == .gapless {
                ContextualGuideNote(
                    guide: .gapless,
                    message: String(localized: "Gapless preserves the original flow of continuous and live albums.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                )
            } else if transitions?.mode.overlapsTracks == true {
                ContextualGuideNote(
                    guide: .crossfade,
                    message: String(localized: "Playback continues without an overlap when the audio route cannot blend tracks.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                )
            }
        }
    }

    // MARK: - 햅틱

    private var hapticsSection: some View {
        Section {
            Toggle(isOn: $appleMusic.musicHapticsEnabled) {
                SettingsRowTitle("Music Haptics")
            }

            SettingsValueRow(
                "System Music Haptics",
                value: appleMusic.musicHapticsEnabled && musicHaptics.isSystemActive
                    ? String(localized: "On", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                    : String(localized: "Off", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
            )

            SettingsActionRow("Accessibility Settings") {
                showHapticsInstructions = true
            }
        } header: {
            SettingsSectionHeader("Haptics")
        } footer: {
            SettingsSectionFooter("Music Haptics needs to be enabled in Accessibility Settings as well.")
        }
    }
}
