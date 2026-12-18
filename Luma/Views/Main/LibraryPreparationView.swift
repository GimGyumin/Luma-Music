// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Shown over the app while the server-reported library change is applied: the local index is
/// rebuilt, album artwork is reconciled, and catalog-derived caches are dropped.
///
/// Indexing and artwork transfers continue after dismissal.
struct LibraryPreparationView: View {
    @Environment(\.appContainer) private var container

    private var preparation: LibraryPreparationService? {
        container?.libraryPreparationService
    }

    private var phase: LibraryPreparationPhase {
        preparation?.phase ?? .checking
    }

    var body: some View {
        ZStack {
            SetupBackground()

            ScrollView {
                VStack(spacing: 32) {
                    Spacer(minLength: 32)
                    PreparationHeader(
                        systemImage: "arrow.triangle.2.circlepath",
                        title: String(localized: "Updating your library", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                        message: bodyCopy
                    )
                    PreparationStepsCard(steps: steps, progress: PreparationStep.overall(steps, activeFraction: activeFraction))
                    Spacer(minLength: 32)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity)
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button(String(localized: "Download Later", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)) {
                container?.libraryPreparationService.deferPresentation()
                container?.albumCoverPreloadService.deferRemainingDownloads()
            }
            .buttonStyle(SetupPrimaryButtonStyle())
            .padding(24)
            .frame(maxWidth: 560).frame(maxWidth: .infinity)
            .background { SetupBackground() }
        }
    }

    private var bodyCopy: String {
        guard let count = preparation?.detectedTrackCount, count > 0 else {
            return String(localized: "New or changed music was found on your server. Luma is re-indexing your library and preparing album artwork.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        }
        return String(
            localized: "Your server now reports \(LumaCountLabel.tracks(count)) — Luma is re-indexing your library and preparing album artwork.",
            bundle: AppUILanguage.localizationBundle,
            locale: AppUILanguage.locale
        )
    }

    private var coverProgress: String? {
        guard phase == .covers, let state = container?.albumCoverPreloadService.state,
              !state.isResolvingInventory && state.libraryTotal > 0 else { return nil }
        return "\(state.availableCompleted) / \(state.libraryTotal)"
    }

    private var titleProgress: String? {
        guard phase == .titles, let progress = LocalizedTitles.shared.progress else { return nil }
        return "\(progress.completed) / \(progress.total)"
    }

    private var steps: [PreparationStep] {
        var steps: [(String, Bool, String?)] = [
            (String(localized: "Library indexing", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
             phaseAtOrPast(.covers), nil),
            (String(localized: "Album covers and background colors", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
             phaseAtOrPast(.syncing), coverProgress),
            (String(localized: "Syncing your library", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
             phaseAtOrPast(.titles), nil),
        ]
        if LocalizedTitles.isEnabled {
            steps.append((String(localized: "Finding titles in your language", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                          phase == .complete, titleProgress))
        }
        return PreparationStep.sequence(steps)
    }

    private var activeFraction: Double? {
        switch phase {
        case .indexing: return container?.libraryIndexService.progress
        case .covers: return container?.albumCoverPreloadService.state.fraction
        case .titles:
            return LocalizedTitles.shared.progress.map { Double($0.completed) / Double(max(1, $0.total)) }
        default: return nil
        }
    }

    private func phaseAtOrPast(_ target: LibraryPreparationPhase) -> Bool {
        let order: [LibraryPreparationPhase] = [.checking, .indexing, .covers, .syncing, .titles, .complete]
        guard let current = order.firstIndex(of: phase),
              let targetIndex = order.firstIndex(of: target) else { return false }
        return current >= targetIndex
    }
}
