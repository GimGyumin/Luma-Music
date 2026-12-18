// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic
import SwiftData
import AppIntents
import OSLog
import UIKit
import Translation

extension AlbumDetailContentView {
    @ViewBuilder
    var albumEditorialTranslationTask: some View {
        #if canImport(Translation)
        if let viewModel, let request = viewModel.editorialTranslation {
            Color.clear
                .translationTask(
                    source: Locale.Language(identifier: AppLanguage.english.code),
                    target: Locale.Language(identifier: request.language.code)
                ) { session in
                    do {
                        let result = try await session.translate(request.text)
                        await viewModel.finishEditorialTranslation(result.targetText, request: request)
                    } catch {
                        await viewModel.finishEditorialTranslation(nil, request: request)
                    }
                }
                .id(request)
                .accessibilityHidden(true)
        }
        #else
        EmptyView()
        #endif
    }

    var albumLoadKey: AlbumDetailViewModel.LoadKey? {
        _ = appLocale
        return container.map { AlbumDetailViewModel.LoadKey($0.serverState) }
    }

    func makeViewModel(using services: AppContainer) -> AlbumDetailViewModel {
        AlbumDetailViewModel(
            albumId: albumId,
            libraryService: services.libraryService,
            downloadService: services.downloadService,
            toastService: services.toastService,
            serverState: services.serverState,
            libraryIndex: services.libraryIndexService,
            streamingSettings: services.streamingSettings
        )
    }

    func handleDisappear() {
        if usesSwiftUIAlbumLifecycle { suspendAlbumPresentation() }
        Logger.ui.debug("[NAV] album disappear instance=\(pageInstanceID, privacy: .public) attempt=\(albumNavigationAttempt, privacy: .public) album=\(albumId, privacy: .public)")
        openTrace?.finish(.cancelled)
        openTrace = nil
        // The close is measured up to the next main-actor turn, once the pop has settled.
        let closeTrace = DiagnosticsCenter.shared.begin(.albumClose)
        Task {
            await Task.yield()
            closeTrace.finish(Task.isCancelled ? .cancelled : .success)
        }
    }

    func suspendAlbumPresentation() {
        appleArtworkAppearance = .departed
        viewModel?.suspendPendingLoad()
    }

    func handleAppear() {
        Logger.ui.debug("[NAV] album appear instance=\(pageInstanceID, privacy: .public) attempt=\(albumNavigationAttempt, privacy: .public) album=\(albumId, privacy: .public)")
        guard openTrace == nil else { return }
        let trace = DiagnosticsCenter.shared.begin(.albumOpen)
        openTrace = trace
        if albumContentVisible { finishOpenTrace() }
    }

    func finishOpenTrace() {
        openTrace?.finish(viewModel?.error == nil ? .success : .failure)
        openTrace = nil
    }
}
