// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

struct RootView: View {
    @Environment(\.appContainer) private var container
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @AppStorage("onboardingComplete") private var onboardingComplete = false
    @AppStorage(AppIntroductionVersion.storageKey) private var seenIntroductionVersion = ""
    @State private var needsLibraryIndexPreparation = LibraryIndexSchema.needsPreparation
    @State private var quickConnectPresented = false
    @State private var playbackFailureShown = false

    var body: some View {
        Group {
            if let serverState = container?.serverState {
                rootContent(serverState)
            }
        }
        .signOutOverlay(isPresented: container?.serverState.isSigningOut == true)
        .sheet(isPresented: .constant(isReady && !onboardingComplete)) {
            InitialSetupPresentation(
                presentsIntroduction: needsIntroduction,
                introductionIsUpdate: !seenIntroductionVersion.isEmpty,
                onContinue: markIntroductionSeen
            )
            .interactiveDismissDisabled()
            .presentationDragIndicator(.hidden)
        }
        .sheet(isPresented: .constant(isReady && onboardingComplete && needsIntroduction)) {
            LumaReleaseIntroductionView(isUpdate: true, onContinue: markIntroductionSeen)
        }
        .sheet(isPresented: $quickConnectPresented, onDismiss: {
            container?.quickConnectCoordinator.clearPresentationRequest()
        }) {
            if let container {
                LumaServerSignInSheet(container: container)
                    .presentationSizing(.form)
            }
        }
        .onChange(of: container?.playerState.playbackState) { old, new in
            // Say so once when a song cannot be played, then stay out of the way:
            // the player keeps the track and its position.
            guard case .error(let failure)? = new else { return }
            if case .error? = old { return }
            if case .playbackFailed(let detail) = failure, detail.kind == .cancelled { return }
            playbackFailureShown = true
        }
        .alert(
            String(localized: "Unable to Play", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
            isPresented: $playbackFailureShown
        ) {
            Button(String(localized: "OK", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), role: .cancel) {}
        } message: {
            Text("There was a problem playing this song. Try again later.", bundle: AppUILanguage.localizationBundle)
        }
        .onChange(of: container?.libraryIndexService.hasUsableIndex) { _, ready in
            if ready == true { needsLibraryIndexPreparation = LibraryIndexSchema.needsPreparation }
        }
        .onChange(of: container?.quickConnectCoordinator.hasPendingSession) { _, pending in
            guard onboardingComplete else { return }
            if pending == true || container?.quickConnectCoordinator.presentationRequested == true {
                quickConnectPresented = true
            }
        }
        .onChange(of: container?.quickConnectCoordinator.presentationRequested) { _, requested in
            guard onboardingComplete else { return }
            if requested == true { quickConnectPresented = true }
        }
        .onAppear {
            guard onboardingComplete, let coordinator = container?.quickConnectCoordinator else { return }
            if coordinator.hasPendingSession || coordinator.presentationRequested {
                quickConnectPresented = true
            }
        }
    }

    private var needsIntroduction: Bool {
        AppIntroductionVersion.needsPresentation(seen: seenIntroductionVersion, current: AppIntroductionVersion.current)
    }

    private var isReady: Bool {
        container?.serverState.isLoadingPersistedState == false
    }

    /// Cancels the sign-in and returns to the sign-in screen.
    private func declinePrivacyNotice(accountID: UUID) {
        Task { @MainActor in
            await container?.cancelSignIn(accountID: accountID)
            // Let the notice finish leaving before the next sheet.
            try? await Task.sleep(for: .milliseconds(600))
            quickConnectPresented = true
        }
    }

    private func markIntroductionSeen() {
        seenIntroductionVersion = AppIntroductionVersion.current
    }

    @ViewBuilder
    private func rootContent(_ serverState: ServerState) -> some View {
        if serverState.isLoadingPersistedState {
            ProgressView()
                .controlSize(.large)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color("LaunchBackground").ignoresSafeArea())
        } else {
            // iPhone + iPad share MainTabView. On regular width, `.sidebarAdaptable`
            // provides the floating top tab bar and iPad uses a centered mini player.
            // No blocking preparation screen: the library index builds in the
            // background (MainTabView's sync task, Home's sync card), and optional
            // downloads are offered right after sign-in.
            // The accent comes from the AccentColor asset. Do not force a
            // neutral `.accentColor(.primary)` over the whole app.
            MainTabView(initialAccountID: needsLibraryIndexPreparation ? nil : serverState.authenticatedAccountID)
                .modifier(LibraryPreparationGate())
                // Sign-ins made after setup; setup asks in one of its own steps.
                .modifier(PrivacyConsentPresenter(accountID: serverState.authenticatedAccountID,
                    isActive: onboardingComplete && !needsIntroduction && !quickConnectPresented,
                    onDecline: declinePrivacyNotice))
        }
    }
}

private struct InitialSetupPresentation: View {
    let introductionIsUpdate: Bool
    let onContinue: () -> Void

    @State private var showsIntroduction: Bool
    @State private var waitsForIntroduction: Bool

    init(presentsIntroduction: Bool, introductionIsUpdate: Bool, onContinue: @escaping () -> Void) {
        self.introductionIsUpdate = introductionIsUpdate
        self.onContinue = onContinue
        _showsIntroduction = State(initialValue: presentsIntroduction)
        _waitsForIntroduction = State(initialValue: presentsIntroduction)
    }

    var body: some View {
        OnboardingView(waitsForIntroduction: waitsForIntroduction)
            .sheet(isPresented: $showsIntroduction, onDismiss: { waitsForIntroduction = false }) {
                LumaReleaseIntroductionView(isUpdate: introductionIsUpdate) {
                    onContinue()
                    showsIntroduction = false
                }
            }
    }
}

/// Shows the library-preparation screen while a server-reported library change is applied, and
/// starts the check once the app is past onboarding for the active server.
private struct LibraryPreparationGate: ViewModifier {
    @Environment(\.appContainer) private var container
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @AppStorage("onboardingComplete") private var onboardingComplete = false

    private var accountID: UUID? {
        onboardingComplete ? container?.serverState.authenticatedAccountID : nil
    }

    func body(content: Content) -> some View {
        content
            .overlay {
                if !LumaDashboardLayout.usesIPadLayout(for: horizontalSizeClass),
                   accountID != nil, container?.libraryPreparationService.phase.isPreparing == true,
                   container?.libraryPreparationService.isPresentationDeferred != true {
                    LibraryPreparationView()
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: container?.libraryPreparationService.phase)
            .task(id: accountID) {
                guard let container, let accountID else { return }
                await container.nowPlayingBackgroundPreparation.prepare(using: container)
                guard !Task.isCancelled, self.accountID == accountID else { return }
                await container.libraryPreparationService.prepareIfLibraryChanged(
                    serverService: container.serverService,
                    libraryService: container.libraryService,
                    indexService: container.libraryIndexService,
                    coverPreload: container.albumCoverPreloadService
                )
                // Let the finished checkmarks register before the screen goes away.
                if !Task.isCancelled, self.accountID == accountID, container.libraryPreparationService.phase == .complete {
                    await container.nowPlayingBackgroundPreparation.prepare(using: container, refreshArtwork: true)
                    try? await Task.sleep(for: .milliseconds(600))
                    if !Task.isCancelled, self.accountID == accountID { container.libraryPreparationService.reset() }
                }
            }
    }
}
