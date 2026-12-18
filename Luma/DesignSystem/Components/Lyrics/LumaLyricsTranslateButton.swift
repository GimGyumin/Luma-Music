// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Translate / reveal / clear control for loaded lyrics. Shared by iOS FullPlayer and macOS Expanded player.
/// Long-press (menu) exposes server-provided translation tracks from songLyrics v2.
struct LumaLyricsTranslateButton: View {
    @Bindable var lyricsViewModel: LyricsViewModel
    let contentColor: Color
    var buttonSize: CGFloat = 44
    var iconSize: CGFloat = 15
    /// Over artwork, use a smaller clear-glass disc without reducing the hit area.
    var glassDiameter: CGFloat? = nil
    @ObservedObject private var settings = LyricsTranslationSettings.shared

    private var isActive: Bool {
        (settings.isTranslationEnabled && lyricsViewModel.isShowingTranslation)
            || lyricsViewModel.isShowingPronunciation
    }

    var body: some View {
        if lyricsViewModel.isTranslating {
            chrome(
                ProgressView().tint(contentColor).controlSize(.small),
                interactive: false
            )
        } else {
            Menu {
                Button {
                    HapticFeedback.light.trigger()
                    lyricsViewModel.togglePronunciationVisibility()
                } label: {
                    Label(
                        lyricsViewModel.isShowingPronunciation
                            ? String(localized: "Hide pronunciation", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                            : String(localized: "Show pronunciation", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                        systemImage: lyricsViewModel.isShowingPronunciation
                            ? "captions.bubble.fill"
                            : "captions.bubble"
                    )
                }
                .disabled(!lyricsViewModel.hasPronunciation)

                if lyricsViewModel.hasPronunciation && !lyricsViewModel.generatedPronunciationIndices.isEmpty {
                    Text(String(localized: "Auto-generated pronunciation", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                }
                if lyricsViewModel.availablePronunciations.count > 1 {
                    Section(String(localized: "Pronunciation Language", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)) {
                        ForEach(lyricsViewModel.availablePronunciations, id: \.lang) { track in
                            Button {
                                HapticFeedback.light.trigger()
                                Task { await lyricsViewModel.selectPronunciation(lang: track.lang) }
                            } label: {
                                if lyricsViewModel.isShowingPronunciation && lyricsViewModel.selectedPronunciationLang == track.lang {
                                    Label(track.title, systemImage: "checkmark")
                                } else {
                                    Text(track.title)
                                }
                            }
                        }
                    }
                }
                if settings.isTranslationEnabled { translationActions }

            } label: {
                chrome(
                    Image(systemName: "translate")
                        .font(.system(size: iconSize, weight: .semibold))
                        .foregroundStyle(isActive ? Color.black.opacity(0.72) : contentColor),
                    interactive: true
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("lyrics.layers")
            .accessibilityLabel(
                settings.isTranslationEnabled && lyricsViewModel.isShowingTranslation
                    ? "Hide translation"
                    : "Translate lyrics"
            )
        }
    }

    @ViewBuilder
    private var translationActions: some View {
        Button {
            HapticFeedback.light.trigger()
            toggleClientTranslation()
        } label: {
            if lyricsViewModel.isShowingTranslation {
                Label(String(localized: "Hide translation", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), systemImage: "translate")
            } else if lyricsViewModel.hasStoredTranslation {
                Label(String(localized: "Show translation", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), systemImage: "translate")
            } else {
                Label(String(localized: "Translate", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), systemImage: "translate")
            }
        }
        .disabled(!lyricsViewModel.needsTranslation)

        if !lyricsViewModel.availableServerTranslations.isEmpty {
            Section(String(localized: "Server translations", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)) {
                ForEach(lyricsViewModel.availableServerTranslations, id: \.lang) { track in
                    Button {
                        HapticFeedback.light.trigger()
                        Task { await lyricsViewModel.selectServerTranslation(lang: track.lang) }
                    } label: {
                        if lyricsViewModel.isShowingTranslation && lyricsViewModel.selectedServerTranslationLang == track.lang {
                            Label(track.title, systemImage: "checkmark")
                        } else {
                            Text(track.title)
                        }
                    }
                }
                if lyricsViewModel.selectedServerTranslationLang != nil {
                    Button(String(localized: "Use app translation", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)) {
                        Task { await lyricsViewModel.selectServerTranslation(lang: nil) }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func chrome<Label: View>(_ label: Label, interactive: Bool) -> some View {
        let selectedTint: Color? = interactive && isActive ? .white.opacity(0.62) : nil
        if let glassDiameter {
            // An explicit, quiet tint uses the clear material rather than the
            // darker regular glass used against app chrome.
            label.lumaGlassButton(size: glassDiameter, tint: selectedTint ?? .white.opacity(0.16),
                                  interactive: interactive)
                .frame(width: buttonSize, height: buttonSize)
                .contentShape(Rectangle())
        } else {
            label.lumaGlassButton(size: buttonSize, tint: selectedTint, interactive: interactive)
        }
    }

    private func toggleClientTranslation() {
        if lyricsViewModel.isShowingTranslation {
            lyricsViewModel.clearTranslation()
        } else if lyricsViewModel.hasStoredTranslation {
            lyricsViewModel.revealTranslation()
        } else {
            Task { await lyricsViewModel.translateCurrentLyrics() }
        }
    }
}
