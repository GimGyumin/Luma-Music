// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// Presents the existing Luma server login from the tab shell or the account menu.
struct LumaServerSignInSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var viewModel: OnboardingViewModel
    @State private var serverNeedingPassword: ServerSnapshot?
    let container: AppContainer
    init(container: AppContainer) {
        self.container = container
        _serverNeedingPassword = State(initialValue: container.serverState.needsCredentialReentry ? container.serverState.activeServer : nil)
        _viewModel = State(initialValue: OnboardingViewModel(
            serverService: container.serverService,
            jellyfinService: container.jellyfinService,
            jellyfinDiscoveryService: container.jellyfinDiscoveryService,
            quickConnect: container.quickConnectCoordinator
        ))
    }

    var body: some View {
        Group {
            if let serverNeedingPassword {
                ServerPasswordSignInSheet(
                    server: serverNeedingPassword,
                    serverService: container.serverService,
                    onFinish: { dismiss() }
                )
            } else {
                OnboardingServerSignInView(viewModel: viewModel, onConnected: { dismiss() }, isSheet: true)
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
            }
        }
        .onAppear { container.libraryPreparationService.deferPresentation() }
        .onDisappear {
            // Closing the sheet is an explicit end; scene background does not
            // dismiss this view, so Safari round-trips keep the same session.
            guard container.quickConnectCoordinator.hasPendingSession else { return }
            Task { await container.quickConnectCoordinator.cancel(clearState: true) }
        }
    }
}
