// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// ListenBrainz settings: an intro the first time, then the recommendations account and the
/// scrobbling token, each with its own connect, reconnect and forget actions.
struct ListenBrainzSettingsView: View {
    @Environment(\.appContainer) private var container
    @Environment(\.dismiss) private var dismiss
    @State private var model: ListenBrainzSettingsViewModel?
    @State private var confirmingUsernameRemoval = false
    @State private var confirmingTokenRemoval = false
    @AppStorage(IntegrationIntroPreference.listenBrainzKey) private var hasSeenIntro = false

    private static let statusDotDiameter: CGFloat = 8

    private func text(_ key: String.LocalizationValue) -> String {
        String(localized: key, bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }

    var body: some View {
        Group {
            if !hasSeenIntro {
                LumaSplashView(
                    title: text("Get Started with ListenBrainz"),
                    summary: text("Keep your listening history and discover fresh releases chosen for you."),
                    icon: "waveform.path.ecg",
                    accent: .red,
                    features: [
                        .init(icon: "clock.arrow.circlepath", title: text("Track your listens"),
                              detail: text("Connect a token to keep your listening history.")),
                        .init(icon: "sparkles", title: text("Discover fresh releases"),
                              detail: text("Find new music based on your listening history."))
                    ],
                    footnote: nil,
                    buttonTitle: text("Get Started"),
                    buttonIdentifier: "listenBrainz.getStarted.continue",
                    onContinue: { hasSeenIntro = true }
                )
                .accessibilityIdentifier("listenBrainz.getStarted")
            } else if let model {
                settingsForm(model)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(hasSeenIntro ? text("ListenBrainz") : text("Get Started with ListenBrainz"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await prepareModel()
        }
    }

    /// Builds the view model the first time the screen appears, then loads both snapshots.
    private func prepareModel() async {
        guard let container else { return }
        if model == nil {
            let service = container.listenBrainzService
            model = ListenBrainzSettingsViewModel(service: service)
        }
        guard let current = model else { return }
        await current.refreshSnapshot()
        await current.refreshScrobblingSnapshot()
    }

    private func settingsForm(_ settings: ListenBrainzSettingsViewModel) -> some View {
        Form {
            aboutListenBrainz()
            recommendationsAccount(settings)
            scrobblingSwitch(settings)
            scrobblingDetails(settings)
        }
        .formStyle(.grouped)
        .modifier(SettingsSubpageStyle())
    }

    // MARK: - About

    private func aboutListenBrainz() -> some View {
        Section {
            Label {
                Text(String(localized: "ListenBrainz is an open-source music scrobbling and recommendation service by the MetaBrainz Foundation. Luma can submit your listening history and surface personalized fresh releases and similar artists.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } icon: {
                SettingsIcon(systemImage: "waveform.path.ecg", color: .red)
            }
            Button(action: openListenBrainzSite) {
                settingsLabel(
                    String(localized: "Visit ListenBrainz", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                    systemImage: "safari.fill",
                    color: .blue
                )
            }
        } header: {
            SettingsSectionHeader(verbatim: String(localized: "About ListenBrainz", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        }
    }

    private func openListenBrainzSite() {
        ExternalLinkOpener.open(LumaURLs.listenBrainz)
    }

    // MARK: - Recommendations connection

    /// Picks the account section from the snapshot: connected, known but switched off, or empty.
    @ViewBuilder
    private func recommendationsAccount(_ settings: ListenBrainzSettingsViewModel) -> some View {
        let current = settings.snapshot
        switch (current.isEnabled, current.username) {
        case (true, .some(let name)):
            connectedSection(settings, username: name, status: current.validationStatus)
        case (false, .some(let name)):
            previouslyConnectedSection(settings, username: name)
        case (_, .none):
            notConnectedSection(settings)
        }
    }

    private func notConnectedSection(_ settings: ListenBrainzSettingsViewModel) -> some View {
        @Bindable var form = settings
        return Section {
            SettingsTextFieldRow(title: "Username", systemImage: "person.fill", color: .blue) {
                TextField(String(localized: "Username", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), text: $form.usernameInput)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .keyboardType(.asciiCapable)
                    .onChange(of: form.usernameInput) {
                        form.validateUsernameInputLocally()
                    }
            }

            Button {
                Task { await form.connect() }
            } label: {
                progressLabel(
                    String(localized: "Connect", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                    busy: form.isProcessing,
                    spinnerFirst: false,
                    systemImage: "link.circle.fill",
                    color: .blue
                )
            }
            .disabled(form.usernameInput.isEmpty || form.usernameInputValidationError != nil || form.isProcessing)

            if let message = form.userFacingError {
                errorFootnote(message)
            }
        } header: {
            recommendationsHeader
        } footer: {
            if let problem = form.usernameInputValidationError {
                Text(problem).foregroundStyle(.red)
            } else {
                Text(String(localized: "Enter your ListenBrainz username to enable music recommendations.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            }
        }
    }

    @ViewBuilder
    private func connectedSection(_ settings: ListenBrainzSettingsViewModel, username: String, status: ValidationStatus) -> some View {
        Section {
            accountRow(
                username,
                caption: String(localized: "Connected as", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                systemImage: "person.crop.circle.fill",
                color: .blue
            )
            LabeledContent {
                statusBadge(for: status)
            } label: {
                settingsLabel(
                    String(localized: "Status", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                    systemImage: "checkmark.circle.fill",
                    color: statusColor(for: status)
                )
            }
            if case .invalid = status {
                Button {
                    Task { await settings.revalidate() }
                } label: {
                    progressLabel(
                        String(localized: "Retry connection", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                        busy: settings.isProcessing,
                        spinnerFirst: true,
                        systemImage: "arrow.clockwise",
                        color: .orange
                    )
                }
                .disabled(settings.isProcessing)
            }
            if let message = settings.userFacingError {
                errorFootnote(message)
            }
        } header: {
            recommendationsHeader
        }

        Section {
            Button {
                Task { await settings.disconnect() }
            } label: {
                progressLabel(
                    String(localized: "Disconnect", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                    busy: settings.isProcessing,
                    spinnerFirst: true,
                    systemImage: "pause.circle.fill",
                    color: .gray
                )
            }
            .disabled(settings.isProcessing)

            forgetUsernameButton
        }
        .forgetListenBrainzUsernameAlert(isPresented: $confirmingUsernameRemoval) {
            Task { await settings.resetCredentials() }
        }
    }

    @ViewBuilder
    private func previouslyConnectedSection(_ settings: ListenBrainzSettingsViewModel, username: String) -> some View {
        Section {
            accountRow(
                username,
                caption: String(localized: "Previously connected as", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                systemImage: "person.crop.circle.badge.clock",
                color: .orange
            )

            Button {
                settings.usernameInput = username
                Task { await settings.connect() }
            } label: {
                progressLabel(
                    String(localized: "Reconnect", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                    busy: settings.isProcessing,
                    spinnerFirst: false,
                    systemImage: "arrow.clockwise.circle.fill",
                    color: .blue
                )
            }
            .disabled(settings.isProcessing)

            forgetUsernameButton

            if let message = settings.userFacingError {
                errorFootnote(message)
            }
        } header: {
            recommendationsHeader
        }
        .forgetListenBrainzUsernameAlert(isPresented: $confirmingUsernameRemoval) {
            Task { await settings.resetCredentials() }
        }
    }

    private var forgetUsernameButton: some View {
        Button(role: .destructive) {
            confirmingUsernameRemoval = true
        } label: {
            settingsLabel(
                String(localized: "Forget username", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                systemImage: "trash.fill",
                color: .red
            )
        }
    }

    private var recommendationsHeader: some View {
        SettingsSectionHeader(verbatim: String(localized: "Recommendations Account", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
    }

    // MARK: - Scrobbling

    private func scrobblingSwitch(_ settings: ListenBrainzSettingsViewModel) -> some View {
        Section {
            Toggle(isOn: scrobblingBinding(for: settings)) {
                settingsLabel(
                    String(localized: "Submit listens to ListenBrainz", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                    systemImage: "dot.radiowaves.left.and.right",
                    color: .red
                )
            }
        } header: {
            SettingsSectionHeader(verbatim: String(localized: "Scrobbling", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        } footer: {
            Text(String(localized: "If your server already relays listens to ListenBrainz, leave this disabled to avoid duplicate scrobbles.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        }
    }

    /// Shows the model's toggle value; a flip is handed to the model, which decides what to save.
    private func scrobblingBinding(for settings: ListenBrainzSettingsViewModel) -> Binding<Bool> {
        Binding(
            get: { settings.isScrobblingToggleOn },
            set: { wanted in Task { await settings.toggleScrobbling(wanted) } }
        )
    }

    /// The connected-token section once a token checks out; the token form while the switch is
    /// on but nothing is connected yet; otherwise nothing.
    @ViewBuilder
    private func scrobblingDetails(_ settings: ListenBrainzSettingsViewModel) -> some View {
        switch settings.scrobblingConnectionState {
        case .connected(let account):
            scrobblingConnectedSection(settings, username: account)
        default:
            if settings.isScrobblingToggleOn {
                scrobblingInputSection(settings)
            }
        }
    }

    private func scrobblingInputSection(_ settings: ListenBrainzSettingsViewModel) -> some View {
        @Bindable var form = settings
        return Section {
            SettingsTextFieldRow(title: "User token", systemImage: "key.fill", color: .orange) {
                SecureField(String(localized: "User token", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), text: $form.tokenInput)
                    .autocorrectionDisabled()
                    .textContentType(.password)
            }

            SettingsTextFieldRow(title: "Server URL", systemImage: "network", color: .gray) {
                TextField(String(localized: "Server URL", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), text: $form.serverURLInput)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
            }

            Button {
                Task { await form.validateScrobblingToken() }
            } label: {
                progressLabel(
                    String(localized: "Validate", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                    busy: form.scrobblingConnectionState == .validating,
                    spinnerFirst: false,
                    systemImage: "checkmark.seal.fill",
                    color: .green
                )
            }
            .disabled(form.tokenInput.isEmpty || form.isScrobblingProcessing)

            if case .failed(let reason) = form.scrobblingConnectionState {
                errorFootnote(reason)
            }
        } header: {
            tokenHeader
        } footer: {
            Text(String(localized: "Find your user token at listenbrainz.org > Profile > Music Services & API.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        }
    }

    @ViewBuilder
    private func scrobblingConnectedSection(_ settings: ListenBrainzSettingsViewModel, username: String?) -> some View {
        let active = settings.scrobblingSnapshot.isEnabled
        Section {
            accountRow(
                username ?? String(localized: "ListenBrainz", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                caption: String(localized: "Connected as", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                systemImage: "person.crop.circle.fill",
                color: .blue
            )
            LabeledContent {
                Text(active ? String(localized: "Active", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale) : String(localized: "Paused", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                    .foregroundStyle(active ? .green : .secondary)
            } label: {
                settingsLabel(
                    String(localized: "Scrobbling", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                    systemImage: "dot.radiowaves.left.and.right",
                    color: active ? .green : .gray
                )
            }
            Button {
                settings.startTokenReplacement()
            } label: {
                settingsLabel(
                    String(localized: "Replace token", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                    systemImage: "key.fill",
                    color: .orange
                )
            }
        } header: {
            tokenHeader
        }

        Section {
            Button(role: .destructive) {
                confirmingTokenRemoval = true
            } label: {
                settingsLabel(
                    String(localized: "Forget credentials", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                    systemImage: "trash.fill",
                    color: .red
                )
            }
            .disabled(settings.isScrobblingProcessing)
        }
        .lumaDestructiveAlert(
            String(localized: "Forget Scrobbling Credentials?", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
            isPresented: $confirmingTokenRemoval,
            message: String(localized: "Your token will be removed and scrobbling disabled. You can reconnect anytime.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
            destructiveButtonTitle: String(localized: "Forget", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        ) {
            Task { await settings.resetScrobblingToken() }
        }
    }

    private var tokenHeader: some View {
        SettingsSectionHeader(verbatim: String(localized: "Token", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
    }

    // MARK: - Shared rows

    /// Icon-and-title label used by most rows on this screen.
    private func settingsLabel(_ title: String, systemImage: String, color: Color) -> some View {
        Label {
            Text(title)
        } icon: {
            SettingsIcon(systemImage: systemImage, color: color)
        }
    }

    /// Like `settingsLabel`, plus a small spinner while `busy` is true: before the title when
    /// `spinnerFirst` is set, after it otherwise.
    private func progressLabel(_ title: String, busy: Bool, spinnerFirst: Bool, systemImage: String, color: Color) -> some View {
        Label {
            HStack(spacing: LumaSpacing.s) {
                if busy && spinnerFirst {
                    ProgressView().scaleEffect(0.8)
                }
                Text(title)
                if busy && !spinnerFirst {
                    ProgressView().scaleEffect(0.8)
                }
            }
        } icon: {
            SettingsIcon(systemImage: systemImage, color: color)
        }
    }

    /// An account name on the trailing side, with a captioned icon label on the leading side.
    private func accountRow(_ name: String, caption: String, systemImage: String, color: Color) -> some View {
        LabeledContent {
            Text(name).fontWeight(.medium)
        } label: {
            settingsLabel(caption, systemImage: systemImage, color: color)
        }
    }

    private func errorFootnote(_ message: String) -> some View {
        Text(message)
            .font(.footnote)
            .foregroundStyle(.red)
    }

    // MARK: - Status badge

    private func statusBadge(for state: ValidationStatus) -> some View {
        let tone = statusColor(for: state)
        return HStack(spacing: 4) {
            Circle()
                .fill(tone)
                .frame(width: Self.statusDotDiameter, height: Self.statusDotDiameter)
            Text(statusTitle(for: state))
                .font(.caption)
                .foregroundStyle(tone)
        }
    }

    private func statusColor(for state: ValidationStatus) -> Color {
        switch state {
        case .invalid: .red
        case .unknown, .validating: .orange
        case .valid: .green
        }
    }

    private func statusTitle(for state: ValidationStatus) -> String {
        switch state {
        case .unknown: String(localized: "Validation pending", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case .validating: String(localized: "Validating…", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case .valid: String(localized: "Connected", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case .invalid: String(localized: "Connection issue", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        }
    }
}

private extension View {
    /// Confirmation shown before the recommendations username is forgotten.
    func forgetListenBrainzUsernameAlert(isPresented: Binding<Bool>, onForget: @escaping () -> Void) -> some View {
        lumaDestructiveAlert(
            String(localized: "Forget ListenBrainz Account?", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
            isPresented: isPresented,
            message: String(localized: "Your username will be removed. You can reconnect anytime.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
            destructiveButtonTitle: String(localized: "Forget", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
            onDestructive: onForget
        )
    }
}
