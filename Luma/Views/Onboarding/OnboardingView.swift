// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

private enum OnboardingStep: Hashable {
    case language, serverSignIn, serverReentry, privacy, cache, downloads, about, welcome
    case translationLanguages(TranslationDownloadLanguages, available: [Locale.Language])
}

struct OnboardingView: View {
    var isReplay = false
    var onReplayComplete: (() -> Void)? = nil
    var waitsForIntroduction = false
    @Environment(\.appContainer) private var container
    @State private var path: [OnboardingStep] = []
    @State private var serverViewModel: OnboardingViewModel?
    @State private var downloadLanguages: TranslationDownloadLanguages?
    @State private var skippedSignIn = false
    @AppStorage("onboardingComplete") private var onboardingComplete = false
    @AppStorage("luma.onboarding.pendingWelcome") private var pendingWelcome = false
    @AppStorage(AppUILanguage.storageKey) private var appLanguageCode = ""
    @AppStorage(PrivacyConsent.acceptedKey) private var acceptedPrivacyVersion = 0
    /// Set by developer “show onboarding again” — bypasses the upgrade skip below.
    @AppStorage(AppContainer.DeveloperSettingsKey.forceOnboardingReplay)
    private var forceOnboardingReplay = false

    private var hasExistingServer: Bool {
        (isReplay || forceOnboardingReplay) && container?.serverState.activeServer != nil
    }

    private var isFirstRun: Bool {
        !onboardingComplete && !isReplay && !forceOnboardingReplay
    }

    private var canSkipFirstSignIn: Bool {
        isFirstRun && container?.serverState.activeServer == nil
    }

    private var appLocale: Locale {
        let code = appLanguageCode.isEmpty ? AppLanguage.current.code : appLanguageCode
        return Locale(identifier: code)
    }

    private func advanceFromCache() {
        push(.downloads)
    }

    var body: some View {
        NavigationStack(path: $path) {
            stepContent(.language)
                .navigationDestination(for: OnboardingStep.self) { step in
                    // Steps reached after sign-in must not return to it, so
                    // only those hide the system back button. Every other step
                    // keeps the native back button and swipe-back.
                    if blocksBackNavigation(step) {
                        stepContent(step)
                            .navigationBarBackButtonHidden()
                    } else {
                        stepContent(step)
                    }
                }
        }
        .tint(LumaColors.controlAccent)
        .environment(\.locale, appLocale)
        .onChange(of: container?.quickConnectCoordinator.presentationRequested) { _, requested in
            guard requested == true,
                  container?.quickConnectCoordinator.hasPendingSession == true,
                  path.last != .serverSignIn else { return }
            path = [.serverSignIn]
        }
        .task(id: waitsForIntroduction) {
            guard !waitsForIntroduction else { return }
            if serverViewModel == nil { serverViewModel = makeServerViewModel() }
            // Existing users upgrading: server already set, skip all onboarding steps.
            // Developer replay sets forceOnboardingReplay so this path must not fire.
            if !isReplay, !forceOnboardingReplay, container?.serverState.authenticatedAccountID != nil {
                if pendingWelcome {
                    path = [.welcome]
                } else {
                    onboardingComplete = true
                }
            }
            // A code survives process death; reopen the surface that owns it
            // instead of issuing a second code from the language step.
            if container?.quickConnectCoordinator.hasPendingSession == true,
               path.last != .serverSignIn {
                path = [.serverSignIn]
            }
        }
    }

    @ViewBuilder
    private func stepContent(_ step: OnboardingStep) -> some View {
        switch step {
        case .language:
            OnboardingLanguageStepView(onContinue: continueFromLanguage)

        case let .translationLanguages(selection, available):
            OnboardingTranslationLanguagePicker(
                languages: available,
                initialSelection: selection,
                onSelect: {
                    downloadLanguages = $0
                    pop()
                }
            )

        case .serverSignIn:
            if let serverViewModel {
                OnboardingServerSignInView(
                    viewModel: serverViewModel,
                    // Keep optional services in their own menus; first sign-in ends with
                    // a short introduction before entering the library.
                    onConnected: {
                        if isReplay || forceOnboardingReplay {
                            if let cacheIndex = path.lastIndex(of: .cache) {
                                path = Array(path.prefix(through: cacheIndex))
                            } else {
                                push(.cache)
                            }
                        } else {
                            continueAfterSignIn()
                        }
                    },
                    onBack: pop,
                    onSkipSignIn: canSkipFirstSignIn ? { showWelcome(skippingSignIn: true) } : nil,
                    usesExistingNavigationStack: true
                )
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

        case .serverReentry:
            if let container, let server = container.serverState.activeServer {
                ServerPasswordSignInView(
                    server: server, serverService: container.serverService,
                    isSheet: false, onClose: pop, onConnected: { showWelcome() }
                )
            }

        case .privacy:
            // A step of setup rather than a sheet over it.
            ConsentSheet.privacy(
                onAccept: {
                    acceptedPrivacyVersion = PrivacyConsent.version
                    push(.downloads)
                },
                onDecline: cancelSignIn)
            .navigationBarTitleDisplayMode(.inline)

        case .cache:
            OnboardingCacheStepView(
                onSkip: { advanceFromCache() },
                onContinue: { advanceFromCache() },
                totalSteps: 3
            )

        case .downloads:
            OnboardingDownloadsStepView(
                onSkip: finishDownloadsStep,
                onContinue: finishDownloadsStep,
                onReconnect: { push(.serverSignIn) },
                downloadLanguages: $downloadLanguages,
                onEditLanguages: { selection, available in
                    push(.translationLanguages(selection, available: available))
                },
                stepIndex: hasExistingServer ? 1 : 0,
                totalSteps: hasExistingServer ? 3 : 1
            )

        case .about:
            OnboardingAboutView(onContinue: { showWelcome() })

        case .welcome:
            OnboardingWelcomeView(
                onComplete: finishOnboarding,
                showsBackgroundWorkNote: container?.serverState.authenticatedAccountID != nil
            )
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private func blocksBackNavigation(_ step: OnboardingStep) -> Bool {
        switch step {
        case .privacy, .cache, .downloads, .about, .welcome: true
        default: false
        }
    }

    private func makeServerViewModel() -> OnboardingViewModel? {
        container.map {
            OnboardingViewModel(
                serverService: $0.serverService,
                jellyfinService: $0.jellyfinService,
                jellyfinDiscoveryService: $0.jellyfinDiscoveryService,
                quickConnect: $0.quickConnectCoordinator
            )
        }
    }

    /// Declining the notice cancels the sign-in and returns to the sign-in step.
    private func cancelSignIn() {
        Task { @MainActor in
            if let accountID = container?.serverState.authenticatedAccountID {
                await container?.cancelSignIn(accountID: accountID)
            }
            // A fresh form: the previous one still shows the finished connection.
            serverViewModel = makeServerViewModel()
            path = [.serverSignIn]
        }
    }

    /// The privacy notice first, when unanswered, then the optional downloads
    /// (album covers, translation languages).
    private func continueAfterSignIn() {
        let asks = !PrivacyConsent.isSuppressed && acceptedPrivacyVersion < PrivacyConsent.version
        push(asks ? .privacy : .downloads)
    }

    private func push(_ step: OnboardingStep) {
        guard path.last != step else { return }
        path.append(step)
    }

    /// Replays (an account already exists) continue to About; first runs finish.
    private func finishDownloadsStep() {
        if hasExistingServer { push(.about) } else { showWelcome() }
    }

    private func continueFromLanguage() {
        if hasExistingServer {
            push(.cache)
        } else if container?.serverState.needsCredentialReentry == true {
            push(.serverReentry)
        } else {
            push(.serverSignIn)
        }
    }

    private func pop() {
        guard !path.isEmpty else { return }
        path.removeLast()
    }

    private func showWelcome(skippingSignIn: Bool = false) {
        skippedSignIn = skippingSignIn
        if isFirstRun && !skippingSignIn { pendingWelcome = true }
        push(.welcome)
    }

    private func finishOnboarding() {
        if isReplay {
            onReplayComplete?()
            return
        }
        guard skippedSignIn || container?.serverState.authenticatedAccountID != nil else {
            onboardingComplete = false
            path.removeAll()
            return
        }
        forceOnboardingReplay = false
        pendingWelcome = false
        // Users can listen as soon as sign-in succeeds. Search prepares in the
        // background; full-library artwork can be requested from Storage.
        container?.libraryPreparationService.deferPresentation()
        if let container, container.serverState.authenticatedAccountID != nil {
            container.libraryIndexService.ensureIndexed(using: container.libraryService)
        }
        onboardingComplete = true
    }
}

#Preview {
    OnboardingView()
}
