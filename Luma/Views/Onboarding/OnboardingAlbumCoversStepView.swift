// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Shown right after sign-in: optional downloads in one place — full-library
/// album covers and the Apple Translation languages for lyrics. Nothing starts
/// until the listener asks; Download Later continues to the app.
struct OnboardingDownloadsStepView: View {
    let onSkip: () -> Void
    let onContinue: () -> Void
    let onReconnect: () -> Void
    @Binding var downloadLanguages: TranslationDownloadLanguages?
    let onEditLanguages: (TranslationDownloadLanguages, [Locale.Language]) -> Void
    var stepIndex = 0
    var totalSteps = 1

    @Environment(\.appContainer) private var container
    @State private var downloadAttempt = 0

    private var hasActiveServer: Bool { container?.serverState.activeServer != nil }

    var body: some View {
        OnboardingStepView(
            icon: "arrow.down.circle",
            title: String(localized: "Downloads", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
            subtitle: String(localized: "Download album covers and translation languages now, or later in Settings.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
            stepIndex: stepIndex,
            totalSteps: totalSteps,
            onSkip: {
                guard hasActiveServer else { onReconnect(); return }
                container?.albumCoverPreloadService.pauseAutomaticDownloads()
                container?.libraryPreparationService.deferPresentation()
                onSkip()
            },
            onContinue: { if hasActiveServer { onContinue() } else { onReconnect() } },
            skipTitle: String(localized: "Download Later", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
            showsStepCount: totalSteps > 1
        ) {
            if let service = container?.albumCoverPreloadService {
                Section(String(localized: "Album Covers", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)) {
                    VStack(alignment: .leading, spacing: 12) {
                        let state = service.state
                        if let title = state.colorPreparationTitle {
                            ProgressView(value: Double(state.colorsCompleted), total: Double(max(state.colorsTotal, 1))) {
                                Text(title)
                            }
                        } else if service.state.isDownloading {
                            if service.state.isResolvingInventory {
                                ProgressView()
                            } else {
                                ProgressView(value: service.state.fraction)
                                    .progressViewStyle(.linear)
                                    .tint(.purple)
                            }
                            Text(String(localized: "Downloading covers…", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        } else if service.state.isComplete && hasActiveServer {
                            Label {
                                Text(String(localized: "All album covers downloaded", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                            } icon: {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                            }
                            .font(.body)
                        } else {
                            Label {
                                Text(String(localized: "Album covers and background colors", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                            } icon: {
                                SettingsIcon(systemImage: "square.stack.3d.up.fill", color: .purple)
                            }
                        }

                        if !state.isDownloading && state.colorPreparationTitle == nil && (!state.isComplete || !hasActiveServer) {
                            Button {
                                if container?.serverState.activeServer == nil { onReconnect() }
                                else { downloadAttempt += 1 }
                            } label: {
                                Text(String(localized: "Download Now", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                                    .font(.body.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(SetupPrimaryButtonStyle())
                        }

                        if !hasActiveServer {
                            Text(LumaError.serverNotConfigured.localizedDescription)
                                .font(.footnote)
                                .foregroundStyle(.red)
                                .fixedSize(horizontal: false, vertical: true)
                        } else if let error = service.state.errorMessage, !service.state.isDownloading {
                            Text(error)
                                .font(.footnote)
                                .foregroundStyle(.red)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !service.state.isResolvingInventory && service.state.libraryTotal > 0 {
                            Text("\(service.state.availableCompleted) / \(service.state.libraryTotal)")
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }

                        Text(String(localized: "Covers are stored in the Artwork Cache. You can manage full-library downloads from Settings → Storage.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
            }
            OnboardingTranslationDownloadSection(selection: $downloadLanguages, onEditLanguages: onEditLanguages)
        }
        .task(id: downloadAttempt) {
            guard downloadAttempt > 0, let container, container.serverState.activeServer != nil,
                  !container.albumCoverPreloadService.state.isComplete else { return }
            await container.albumCoverPreloadService.downloadAllCovers()
        }
    }
}
