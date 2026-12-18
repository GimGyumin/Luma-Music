// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

struct AudioQualitySettingsView: View {
    @Bindable var settings: StreamingSettings
    @Environment(\.appContainer) private var container

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $settings.losslessAudioEnabled) {
                    SettingsRowTitle("Lossless Audio")
                }
            } footer: {
                ContextualGuideNote(
                    guide: .losslessAudio,
                    message: String(localized: "Lossless keeps the server's original audio. Hi-Res depends on the source file, connection, and output device; Bluetooth may reduce it.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                )
            }
            Section {
                SettingsNavigationRow("Wi-Fi Streaming", value: settings.formatForCurrentNetwork(isLimited: false).title) {
                    AudioQualitySelectionView(title: "Wi-Fi Streaming", selection: $settings.wifiFormat,
                                              losslessEnabled: settings.losslessAudioEnabled)
                }
                SettingsNavigationRow("Cellular Streaming", value: settings.formatForCurrentNetwork(isLimited: true).title) {
                    AudioQualitySelectionView(title: "Cellular Streaming", selection: $settings.cellularFormat,
                                              losslessEnabled: settings.losslessAudioEnabled,
                                              confirmsLossless: true)
                }
            } footer: {
                SettingsSectionFooter("Changes apply to new streams and downloads. Previously downloaded and cached music keeps its existing quality. Turning lossless back on restores your saved quality choices.")
            }
            Section {
                SettingsNavigationRow("Server Playback Method", value: settings.effectiveJellyfinRoute.choiceTitle) {
                    ServerPlaybackMethodSelectionView(settings: settings)
                }
            } footer: {
                SettingsSectionFooter("Automatic follows the selected audio quality. A manual original-file method and spatial audio may use the original source regardless of the lossless switch.")
            }
        }
        .formStyle(.grouped)
        .modifier(SettingsSubpageStyle())
        .navigationTitle(Text("Audio Quality"))
        // A new quality applies from the next song; a next song prepared at the old one is redone.
        .onChange(of: settings.wifiFormat) { _, _ in
            Task { await container?.playerService.streamingQualitySettingsDidChange() }
        }
        .onChange(of: settings.cellularFormat) { _, _ in
            Task { await container?.playerService.streamingQualitySettingsDidChange() }
        }
        .onChange(of: settings.losslessAudioEnabled) { _, _ in
            Task { await container?.playerService.streamingQualitySettingsDidChange() }
        }
        // Hi-Res Lossless turns blending off and back on.
        .onChange(of: settings.blocksTrackBlending) { _, _ in
            Task { await container?.playerService.crossfadeSettingsDidChange() }
        }
    }
}

struct DownloadQualitySettingsView: View {
    @Bindable var settings: StreamingSettings

    var body: some View {
        AudioQualitySelectionView(title: "Downloads", selection: $settings.downloadFormat,
                                  isStreaming: false, losslessEnabled: settings.losslessAudioEnabled)
    }
}

/// Retain Luma's real codec choices; never promise a sample-rate conversion the server cannot do.
struct AudioQualitySelectionView: View {
    let title: LocalizedStringKey
    @Binding var selection: CacheFormat
    var isStreaming = true
    var losslessEnabled = true
    /// Cellular: choosing a Lossless tier asks first, as Music does.
    var confirmsLossless = false
    @State private var pendingLossless: CacheFormat?

    private func text(_ key: String.LocalizationValue) -> String {
        String(localized: key, bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }

    private var items: [CacheFormat] {
        (isStreaming ? CacheFormat.streamingCases : CacheFormat.selectableCases).filter { format in
            losslessEnabled || (!format.isLossless && (isStreaming || format != .matchStream))
        }
    }

    var body: some View {
        SettingsChoiceList(
            navigationTitle: title,
            footer: isStreaming
                ? "Lossless streaming uses more data. Lossless plays up to 24-bit/44.1 kHz. Hi-Res Lossless plays the original file, including high-resolution audio, and turns off AutoMix and Crossfade. Availability depends on your server, connection, and audio device."
                : "Lossless files use more storage on your device. Downloads preserve the original file's resolution when available. Previously downloaded songs keep their existing quality.",
            items: items,
            selection: Binding(
                get: {
                    if isStreaming {
                        return StreamingSettings.effectiveStreamingPreference(selection, losslessEnabled: losslessEnabled)
                    }
                    return StreamingSettings.effectiveFormat(selection, losslessEnabled: losslessEnabled)
                },
                set: { format in
                    if confirmsLossless, format.isLossless, format != selection {
                        pendingLossless = format
                    } else {
                        selection = format
                    }
                }
            ),
            subtitle: { format in
                if format == .matchStream {
                    return isStreaming
                        ? String(localized: "Adjusts quality based on network conditions and measured speed", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                        : String(localized: "Original file without conversion", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                }
                return format.subtitle
            }
        )
        .alert(pendingLossless == .flacOriginal ? text("Confirm Hi-Res Lossless Streaming") : text("Confirm Lossless Streaming"),
               isPresented: Binding(get: { pendingLossless != nil }, set: { if !$0 { pendingLossless = nil } }),
               presenting: pendingLossless) { format in
            Button(format == .flacOriginal ? text("Stream Hi-Res Lossless") : text("Stream Lossless")) {
                selection = format
            }
            Button(text("Cancel"), role: .cancel) {}
        } message: { format in
            Text(format == .flacOriginal
                 ? text("Hi-Res Lossless streaming uses much more data than High Quality and isn’t recommended over cellular.") + "\n\n"
                    + text("While Hi-Res Lossless is on, AutoMix and Crossfade aren’t available.")
                 : text("Lossless streaming uses much more data than High Quality and isn’t recommended over cellular."))
        }
    }
}

