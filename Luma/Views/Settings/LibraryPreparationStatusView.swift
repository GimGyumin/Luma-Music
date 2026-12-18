// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// One account entry, backed by the same services that feed the Live Activity.
struct LibraryPreparationAccountSection: View {
    @Environment(\.appContainer) private var container

    var body: some View {
        if let container, container.serverState.activeServer != nil,
           (container.albumCoverPreloadService.state.isDownloading && !container.albumCoverPreloadService.state.isComplete)
            || container.albumCoverPreloadService.state.colorPreparationTitle != nil
            || container.libraryIndexService.isPreparing
            || container.libraryIndexService.lastError != nil
            || container.libraryPreparationService.phase.isPreparing
            || container.libraryPreparationService.phase == .failed {
            Section {
                NavigationLink {
                    LibraryPreparationStatusView()
                } label: {
                    HStack(spacing: 14) {
                        PreparationStatusIcon()
                        Text(String(localized: "Optimizing Your Library", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                            .font(.body)
                    }
                    .padding(.vertical, 8)
                }
                .accessibilityIdentifier("account.libraryPreparation")
            }
        }
    }
}

struct LibraryPreparationStatusView: View {
    @Environment(\.appContainer) private var container

    private func text(_ key: String.LocalizationValue) -> String {
        String(localized: key, bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top, spacing: 16) {
                    PreparationStatusIcon()
                    VStack(alignment: .leading, spacing: 16) {
                        Text(text("Optimizing Your Library"))
                            .font(.title3.weight(.semibold))
                        Text(BulkArtworkPreference.isEnabled && container?.albumCoverPreloadService.state.isDownloading == true && container?.albumCoverPreloadService.state.isComplete != true
                            ? text("Keep using Luma while your album covers download and your library is prepared for search. Progress is saved automatically, so completed downloads are not repeated.")
                            : text("Keep using Luma while your library is prepared for search."))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        if let container {
                            let covers = container.albumCoverPreloadService.state
                            if let title = covers.colorPreparationTitle {
                                Text(title)
                                    .font(.subheadline.weight(.medium))
                                ProgressView(value: Double(covers.colorsCompleted), total: Double(max(1, covers.colorsTotal)))
                            } else if covers.isDownloading && !covers.isComplete {
                                Text(text("Downloading album covers…"))
                                    .font(.subheadline.weight(.medium))
                                if !covers.isResolvingInventory && covers.libraryTotal > 0 {
                                    ProgressView(value: covers.fraction)
                                    Text("\(covers.availableCompleted) / \(covers.libraryTotal)")
                                        .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                                } else {
                                    ProgressView()
                                }
                            } else if (covers.isComplete || !BulkArtworkPreference.isEnabled),
                                      container.libraryIndexService.hasUsableIndex,
                                      !container.libraryIndexService.isPreparing,
                                      container.libraryIndexService.lastError == nil {
                                Label(text("Preparation complete"), systemImage: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                            } else if covers.errorMessage == nil,
                                      container.libraryIndexService.lastError == nil {
                                Text(text("Preparation will continue automatically when a connection is available."))
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                            if let titles = LocalizedTitles.shared.progress {
                                Text(text("Finding titles in your language"))
                                    .font(.subheadline.weight(.medium))
                                ProgressView(value: Double(titles.completed), total: Double(max(1, titles.total)))
                                Text("\(titles.completed) / \(titles.total)")
                                    .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            if container.libraryIndexService.isIndexing {
                                Text(text("Library indexing"))
                                    .font(.subheadline.weight(.medium))
                                ProgressView(value: container.libraryIndexService.progress)
                            }
                            if let error = container.libraryIndexService.lastError {
                                Text(error.displayMessage)
                                    .font(.footnote).foregroundStyle(.secondary)
                                Button(text("Retry")) {
                                    Task { await retryPreparation(in: container) }
                                }
                            }
                            if BulkArtworkPreference.isEnabled, let error = covers.errorMessage {
                                Text(error).font(.footnote).foregroundStyle(.secondary)
                                Button(text("Retry")) {
                                    Task { await retryPreparation(in: container) }
                                }
                            }
                        }

                        Divider()
                        GuideLinkButton(guide: .libraryPreparation)
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(22)
                .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 26))
            }
            .padding(.horizontal, 20)
            .padding(.top, 40)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(text("Optimizing Your Library"))
        .navigationBarTitleDisplayModeInline()
        .modifier(SettingsSubpageStyle())
    }

    @MainActor
    private func retryPreparation(in container: AppContainer) async {
        if container.libraryPreparationService.phase == .failed {
            container.libraryPreparationService.reset()
            await container.libraryPreparationService.prepareIfLibraryChanged(
                serverService: container.serverService,
                libraryService: container.libraryService,
                indexService: container.libraryIndexService,
                coverPreload: container.albumCoverPreloadService
            )
        } else if container.libraryIndexService.lastError != nil {
            _ = await container.libraryIndexService.rebuildAndWait(using: container.libraryService)
        } else if BulkArtworkPreference.isEnabled {
            await container.albumCoverPreloadService.downloadAllCovers()
        }
    }
}

private struct PreparationStatusIcon: View {
    var body: some View {
        Image(systemName: "arrow.triangle.2.circlepath")
            .font(.system(size: 24, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .background(.blue.gradient, in: RoundedRectangle(cornerRadius: 11))
            .accessibilityHidden(true)
    }
}
