// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// A stable, staged sign-in surface. Secondary setup lives in an options sheet.
struct OnboardingServerSignInView: View {
    @Bindable var viewModel: OnboardingViewModel
    let onConnected: () -> Void
    var onBack: (() -> Void)? = nil
    var isSheet = false
    var onSkipSignIn: (() -> Void)? = nil
    var usesExistingNavigationStack = false

    @Environment(\.locale) private var locale
    @Environment(\.appContainer) private var container
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedField: Field?
    @State private var stage: Stage = .server
    @State private var showsOptions = false
    @State private var didChooseSkip = false
    @State private var isShowingHTTPConfirmation = false
    @State private var isConnecting = false
    @State private var showsSignInError = false
    @State private var pendingConnection: PendingConnection = .password
    @State private var quickConnectTask: Task<Void, Never>?
    @State private var quickConnectWatchdog: Task<Void, Never>?
    @State private var didFinishQuickConnect = false

    private enum Field: Hashable { case url, username, password }
    private enum Stage { case server, credentials, quickConnect }
    private enum PendingConnection { case password, quickConnect }
    private var isBusy: Bool { isConnecting || viewModel.isLoading }
    private var isFinishingSignIn: Bool {
        isConnecting || viewModel.quickConnectState == .completing || viewModel.quickConnectState == .authenticated
    }
    private func text(_ key: String.LocalizationValue) -> String {
        String(localized: key, bundle: AppUILanguage.localizationBundle(for: locale), locale: locale)
    }

    var body: some View {
        Group {
            if usesExistingNavigationStack {
                signInContent
            } else {
                NavigationStack { signInContent }
            }
        }
        .interactiveDismissDisabled(isFinishingSignIn)
        .alert("Use an unencrypted connection?", isPresented: $isShowingHTTPConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Continue Anyway", role: .destructive) {
                switch pendingConnection {
                case .password: Task { await connect() }
                case .quickConnect: startQuickConnect()
                }
            }
        } message: {
            Text("HTTP can expose your server address, username, password, and music traffic to people on the network. Continue only on a network you trust.")
        }
    }

    private var signInContent: some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in
                if stage == .quickConnect {
                    quickConnectContent
                        .frame(minHeight: geometry.size.height, alignment: .top)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 28) {
                            brandHeader
                            stageContent
                            Spacer(minLength: 24)
                            privacyNote
                        }
                        .padding(.horizontal, 32).padding(.top, 16).padding(.bottom, 20)
                        .frame(maxWidth: 540)
                        .frame(minHeight: geometry.size.height, alignment: .top)
                        .frame(maxWidth: .infinity)
                    }
                    .scrollDismissesKeyboard(.interactively)
                }
            }
        }
        .background { SetupBackground() }
        // A real navigation bar: the system supplies the back chevron, the X,
        // their Liquid Glass and swipe-back. Do not hide it and redraw a header.
        .navigationTitle(stage == .quickConnect ? viewModel.derivedDisplayName : "")
        .navigationBarTitleDisplayMode(.inline)
        // The first stage pops with the system back button (same as `onBack`).
        // Inner stages step back within this screen, so they replace it.
        .navigationBarBackButtonHidden(stage != .server || isFinishingSignIn)
        .toolbar { signInToolbar }
        .safeAreaInset(edge: .bottom, spacing: 0) { if stage != .quickConnect { actions } }
        .accessibilityHidden(isSheet && isConnecting)
        .allowsHitTesting(!isSheet || !isConnecting)
        .overlay {
            if isSheet && isConnecting {
                ProgressView(text("Signing In…"))
                    .accessibilityIdentifier("luma.account.signing-in")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background { SetupBackground() }
            }
        }
        .sheet(isPresented: $showsOptions, onDismiss: {
            if didChooseSkip {
                didChooseSkip = false
                onSkipSignIn?()
            }
        }) {
            OnboardingSignInOptionsView(viewModel: viewModel, onQuickConnect: {
                showsOptions = false
                requestQuickConnect()
            }, onSkipSignIn: onSkipSignIn == nil ? nil : { didChooseSkip = true })
            .presentationDetents([.large])
            .presentationDragIndicator(.hidden)
        }
        .task { await viewModel.discoverLANServers() }
        .task(id: viewModel.jellyfinProbeKey) { await viewModel.probeJellyfin() }
        .task {
            guard viewModel.hasPendingQuickConnect else { return }
            stage = .quickConnect
            viewModel.resumeQuickConnect()
            if case .authenticated = viewModel.quickConnectState {
                finishQuickConnectIfNeeded()
            }
        }
        .onChange(of: viewModel.jellyfinProbeKey) { _, _ in
            // Resuming a persisted session fills the server URL, which changes
            // the probe key; that must not cancel the code being restored.
            if stage == .quickConnect, viewModel.hasPendingQuickConnect { return }
            cancelQuickConnect()
            if stage == .quickConnect { stage = .server }
        }
        .onChange(of: viewModel.quickConnectState) { _, newState in
            quickConnectStateChanged(to: newState)
        }
        .alert(signInErrorTitle, isPresented: $showsSignInError) {
            Button(text("OK")) {}
        } message: {
            if container?.serverState.isOnline == false {
                Text(text("Connect to the internet to sign in."))
            } else if stage == .quickConnect, case .failed(let message) = viewModel.quickConnectState {
                Text(message)
            } else if let failure = viewModel.connectionError {
                Text(failure.presentation.description)
            }
        }
    }

    /// Close (X) dismisses a modal presentation from its first stage; Back
    /// steps from Quick Connect or credentials to the previous stage. Both are
    /// standard toolbar items, never content-area buttons (a role button
    /// outside a toolbar renders as a text label).
    @ToolbarContentBuilder
    private var signInToolbar: some ToolbarContent {
        if stage == .server, isSheet || !usesExistingNavigationStack {
            ToolbarItem(placement: .cancellationAction) {
                LumaToolbarCloseButton { dismiss() }
                    .accessibilityLabel(text("Close"))
                    .accessibilityIdentifier("luma.account.close-sign-in")
                    .disabled(isFinishingSignIn)
            }
        } else if stage != .server {
            ToolbarItem(placement: .navigation) {
                Button(action: stepBack) {
                    Label(text("Back"), systemImage: "chevron.backward")
                }
                .accessibilityIdentifier("onboarding.server.back")
                .disabled(isFinishingSignIn)
            }
        }
    }

    private var brandHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            LumaSignInLogo()
                .opacity(isConnecting ? 0 : 1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            Text(stage == .quickConnect ? text("Quick Connect") : text("Sign in to Luma"))
                .font(.title.bold()).accessibilityAddTraits(.isHeader)
            Text(stage == .server ? text("Connect your music server to listen to your library.")
                 : stage == .credentials ? text("Enter your username and password to continue.")
                 : text("Approve this device from your server to continue."))
                .font(.title3)
                .foregroundStyle(.secondary)
                .wrapsWithoutTruncating()
        }
    }

    @ViewBuilder private var stageContent: some View {
        switch stage {
        case .server:
            VStack(alignment: .leading, spacing: 14) {
                // Bare-host prompt (`verbatim` so no catalog entry is generated): no scheme is required here.
                TextField(
                    text: $viewModel.serverURL,
                    prompt: Text(verbatim: "music.example.com")
                ) {
                    EmptyView()
                }
                    .textContentType(.URL)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    .submitLabel(.continue)
                    .focused($focusedField, equals: .url)
                    .onSubmit { continueFromServer() }
                    .textFieldStyle(.plain)
                    .padding(20)
                    .background(.quaternary.opacity(0.45), in: Capsule())
                    .accessibilityLabel(text("Server address"))
                    .accessibilityIdentifier("onboarding.server.url")
                // The placeholder is a bare host on purpose: no scheme is required in this field.
                Text(text("Enter your server address, such as music.example.com. HTTPS is added automatically."))
                    .font(.footnote).foregroundStyle(.secondary)
                if URLComponents(string: viewModel.serverURL.trimmingCharacters(in: .whitespacesAndNewlines))?
                    .scheme?.lowercased() == "http" {
                    Label(text("Unencrypted connection — make sure you are on a trusted network."),
                          systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.orange)
                }
                if viewModel.connectionError == .invalidURL {
                    Text(text("Enter a valid server address."))
                        .font(.footnote).foregroundStyle(.red)
                }
            }
        case .credentials:
            VStack(alignment: .leading, spacing: 18) {
                serverLabel
                VStack(spacing: 0) {
                    TextField(text("Username"), text: $viewModel.username)
                        .textContentType(.username)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .submitLabel(.next)
                        .focused($focusedField, equals: .username)
                        .onSubmit { focusedField = .password }
                        .padding(20)
                        .accessibilityIdentifier("onboarding.server.username")
                    Divider().padding(.horizontal, 20)
                    SecureField(text("Password"), text: $viewModel.password)
                        .textContentType(.password)
                        .submitLabel(.go)
                        .focused($focusedField, equals: .password)
                        .onSubmit { requestConnect() }
                        .padding(20)
                        .accessibilityIdentifier("onboarding.server.password")
                }
                .textFieldStyle(.plain)
                .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 26))
                .disabled(isBusy)
            }
        case .quickConnect:
            EmptyView()
        }
    }

    private var serverLabel: some View {
        HStack(spacing: 8) {
            Image(systemName: "server.rack").foregroundStyle(.secondary)
            Text(viewModel.derivedDisplayName).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            Button(text("Change")) { cancelQuickConnect(); stage = .server }
                .disabled(isConnecting)
        }
        .font(.footnote)
    }

    private var privacyNote: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: "lock.shield.fill").font(.title2).foregroundStyle(LumaColors.accent)
            Text(text("Your sign-in details are stored securely in this device’s Keychain."))
                .font(.footnote).foregroundStyle(.secondary)
                .wrapsWithoutTruncating()
        }
    }

    private var actions: some View {
        VStack(spacing: 12) {
            Button {
                switch stage {
                case .server: continueFromServer()
                case .credentials: requestConnect()
                case .quickConnect: break
                }
            } label: {
                HStack(spacing: 10) {
                    if isConnecting || (viewModel.isLoading && stage == .credentials) { ProgressView().tint(.white) }
                    Text(isBusy ? text("Signing In…") : text("Continue"))
                }
            }
            .buttonStyle(SetupPrimaryButtonStyle(isCapsule: true))
            .disabled(!primaryEnabled)
            .accessibilityIdentifier("onboarding.server.continue")
            Button {
                focusedField = nil
                showsOptions = true
            } label: {
                Text(text("Other Sign-In Options"))
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 52)
            }
            .lumaGlassAction()
            .disabled(isBusy)
            .accessibilityIdentifier("onboarding.server.options")
        }
        .padding(.horizontal, 32).padding(.top, 12).padding(.bottom, 18)
        .frame(maxWidth: 540).frame(maxWidth: .infinity)
        .background { SetupBackground() }
    }

    private var primaryEnabled: Bool {
        if stage == .quickConnect { return false }
        return !isBusy && (stage == .server ? viewModel.hasEnteredServerURL : viewModel.canSubmit)
    }

    private var quickConnectContent: some View {
        ScrollView {
            VStack(spacing: 0) {
                LumaSignInLogo(size: 72)
                    .opacity(isFinishingSignIn ? 0 : 1)
                    .padding(.top, 24)
                Text(text("Open your server in a browser, choose Quick Connect, and approve this code."))
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .wrapsWithoutTruncating()
                    .padding(.top, 24)

                Spacer(minLength: 72)

                switch viewModel.quickConnectState {
                case .idle, .starting:
                    VStack(spacing: 18) {
                        ProgressView()
                            .controlSize(.large)
                        Text(text("Preparing Quick Connect…"))
                            .foregroundStyle(.secondary)
                    }
                case .cancelled:
                    VStack(spacing: 20) {
                        Label(text("Quick Connect Failed"), systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                        Button(text("Try Quick Connect Again")) { requestQuickConnect() }
                            .buttonStyle(SetupPrimaryButtonStyle())
                            .disabled(isBusy)
                    }
                case .completing:
                    VStack(spacing: 18) {
                        ProgressView()
                            .controlSize(.large)
                        Text(text("Verifying Account…"))
                            .foregroundStyle(.secondary)
                    }
                case .authenticated:
                    VStack(spacing: 18) {
                        Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(.green)
                            .accessibilityHidden(true)
                        Text(text("Signed In")).font(.headline)
                    }
                case .awaitingApproval(let code):
                    QCCodeView(pairingCode: code, status: text("Waiting for Approval…"))
                    if let problem = container?.quickConnectCoordinator.liveActivityProblem {
                        Text(text(problem.messageKey))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .wrapsWithoutTruncating()
                            .padding(.top, 24)
                            .accessibilityIdentifier("onboarding.server.quickConnectLiveActivityNotice")
                    }
                case .suspended:
                    VStack(spacing: 18) {
                        Image(systemName: "wifi.exclamationmark").font(.title)
                            .foregroundStyle(.secondary)
                        Text(text("Connection Required")).font(.headline)
                        Text(text("Luma will continue when the connection returns."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                case .expired:
                    VStack(spacing: 20) {
                        Label(text("Code Expired"), systemImage: "clock.badge.xmark")
                            .foregroundStyle(.secondary)
                        Button(text("Try Quick Connect Again")) { requestQuickConnect() }
                            .buttonStyle(SetupPrimaryButtonStyle())
                            .disabled(isBusy)
                    }
                case .failed(let message):
                    VStack(spacing: 20) {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                            .wrapsWithoutTruncating()
                        Button(text("Try Quick Connect Again")) { requestQuickConnect() }
                            .buttonStyle(SetupPrimaryButtonStyle())
                            .disabled(isBusy)
                    }
                    .frame(maxWidth: 420)
                }

                Spacer(minLength: 80)
            }
            .padding(.horizontal, 32).frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .accessibilityIdentifier("onboarding.server.quickConnectCode")
    }

    private func continueFromServer() {
        guard !isBusy, viewModel.hasEnteredServerURL else { return }
        focusedField = nil
        viewModel.connectionError = nil
        stage = .credentials
    }

    private func stepBack() {
        focusedField = nil
        if stage == .quickConnect {
            cancelQuickConnect()
            stage = .credentials
            showsOptions = true
            return
        }
        cancelQuickConnect()
        if stage != .server { stage = .server }
        else if let onBack { onBack() }
        else { dismiss() }
    }

    private func cancelQuickConnect() {
        quickConnectTask?.cancel()
        quickConnectTask = nil
        quickConnectWatchdog?.cancel()
        quickConnectWatchdog = nil
        viewModel.resetQuickConnect()
    }

    private func connect() async {
        guard !isConnecting else { return }
        isConnecting = true
        defer { isConnecting = false }
        let submittedServerURL = ServerEndpointNormalizer.openSubsonicBaseURL(from: viewModel.serverURL)
        let submittedUsername = viewModel.username
        let submittedPassword = viewModel.password
        focusedField = nil
        let connected = await viewModel.addServer()
        guard !Task.isCancelled else { return }
        guard connected else {
            showsSignInError = viewModel.connectionError != nil
            return
        }
        guard let accountID = container?.serverState.authenticatedAccountID else { return }
        if let submittedServerURL {
            await PasswordAutoFillOffer.saveAfterSuccessfulLogin(serverURL: submittedServerURL,
                                                                  username: submittedUsername,
                                                                  password: submittedPassword)
        }
        // Keep the AutoFill values intact until the successful transition removes the form.
        guard !Task.isCancelled, container?.serverState.authenticatedAccountID == accountID else { return }
        onConnected()
    }

    private func requestConnect() {
        guard !isBusy, viewModel.canSubmit else { return }
        focusedField = nil
        pendingConnection = .password
        if viewModel.isHTTP { isShowingHTTPConfirmation = true }
        else { Task { await connect() } }
    }

    private var signInErrorTitle: String {
        if stage == .quickConnect { return text("Quick Connect Failed") }
        if container?.serverState.isOnline == false { return text("Unable to Sign In") }
        return switch viewModel.connectionError {
        case .dnsFailure, .cannotConnect, .timeout, .unauthorized: text("Unable to Sign In")
        default: text("Verification Failed")
        }
    }

    private func requestQuickConnect() {
        guard !isBusy, viewModel.hasEnteredServerURL, viewModel.supportsQuickConnect else { return }
        focusedField = nil
        pendingConnection = .quickConnect
        if viewModel.isHTTP { isShowingHTTPConfirmation = true }
        else { startQuickConnect() }
    }

    private func startQuickConnect() {
        quickConnectTask?.cancel()
        quickConnectWatchdog?.cancel()
        didFinishQuickConnect = false
        stage = .quickConnect
        quickConnectWatchdog = Task {
            // Later than the coordinator's own 30-second limit, so that its more
            // specific error is the one shown. `.idle` also draws the spinner.
            try? await Task.sleep(for: .seconds(35))
            guard !Task.isCancelled else { return }
            switch viewModel.quickConnectState {
            case .idle, .starting: break
            default: return
            }
            viewModel.failQuickConnect(
                message: text("The server did not return a Quick Connect code. Try again.")
            )
            showsSignInError = true
        }
        quickConnectTask = Task {
            let started = await viewModel.signInWithQuickConnect()
            guard !Task.isCancelled else { return }
            guard started else {
                if case .failed = viewModel.quickConnectState {} else {
                    viewModel.failQuickConnect(message: text("Quick Connect could not be completed."))
                }
                showsSignInError = true
                return
            }
            // The coordinator owns completion when present; legacy previews and
            // tests still finish through the returned value.
            if viewModel.usesDetachedQuickConnect {
                finishQuickConnectIfNeeded()
            } else {
                onConnected()
            }
        }
    }

    /// Stops the start-up watchdog once Quick Connect has moved past its start, then
    /// finishes on success or surfaces a failure the coordinator reported.
    private func quickConnectStateChanged(to newState: JellyfinQuickConnectLoginState) {
        if newState != .idle, newState != .starting {
            quickConnectWatchdog?.cancel()
            quickConnectWatchdog = nil
        }
        if newState == .authenticated {
            finishQuickConnectIfNeeded()
        } else if case .failed = newState, viewModel.usesDetachedQuickConnect {
            showsSignInError = true
        }
    }

    private func finishQuickConnectIfNeeded() {
        guard !didFinishQuickConnect else { return }
        guard case .authenticated = viewModel.quickConnectState else { return }
        didFinishQuickConnect = true
        onConnected()
    }
}

private struct QCCodeView: View {
    let pairingCode: String
    let status: String

    var body: some View {
        VStack(spacing: 36) {
            Text(pairingCode)
                .font(.system(size: 72, weight: .light, design: .monospaced))
                .tracking(14)
                .lineLimit(1)
                .minimumScaleFactor(0.45)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, minHeight: 112)
                .accessibilityLabel(Text("Quick Connect code"))
                .accessibilityValue(pairingCode)

            HStack(spacing: 10) {
                ProgressView()
                Text(status)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }
}

private extension View {
    /// Lets multi-line text take the height it needs instead of truncating.
    func wrapsWithoutTruncating() -> some View {
        fixedSize(horizontal: false, vertical: true)
    }
}
