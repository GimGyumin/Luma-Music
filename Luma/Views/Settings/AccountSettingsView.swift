// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import OSLog
import SwiftSonic
import SwiftUI

struct AccountSettingsView: View {
    var onLoggedOut: (() -> Void)? = nil
    @Environment(\.appContainer) private var container
    @Environment(\.dismiss) private var dismiss
    @Environment(AccountSheetPresentation.self) private var accountPresentation: AccountSheetPresentation?

    @State private var user: User?
    @State private var statusMessage: String?
    @State private var showChangePassword = false
    @State private var showLogoutConfirm = false
    @State private var showAccountVerification = false

    private var server: ServerSnapshot? { container?.serverState.activeServer }

    var body: some View {
        Form {
            if let server {
                identitySection(server)
                accountDetails
                securitySection(server)
                sessionSection
            }
            if let statusMessage {
                Section {
                    Text(statusMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .modifier(SettingsSubpageStyle())
        .navigationTitle("Account")
        .task(id: server?.id) {
            await loadUser()
        }
        .sheet(isPresented: $showChangePassword) {
            if let server, let serverService = container?.serverService {
                ChangePasswordSheet(server: server, serverService: serverService)
            }
        }
        .modifier(AccountVerificationSignInSheet(isPresented: $showAccountVerification))
        .modifier(AccountSignOutAlert(
            isPresented: $showLogoutConfirm,
            onLoggedOut: { if let onLoggedOut { onLoggedOut() } else { dismiss() } },
            onFailure: { statusMessage = $0 }))
    }

    private func identitySection(_ server: ServerSnapshot) -> some View {
        Section {
            VStack(spacing: LumaSpacing.s) {
                LumaProfileAvatar(username: server.username, size: 64)
                Text(server.username)
                    .font(.title2.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, LumaSpacing.m)
            .listRowBackground(Color.clear)
        }
    }

    @ViewBuilder
    private var accountDetails: some View {
        if let user {
            Section {
                if let email = user.email, !email.isEmpty {
                    SettingsValueRow("Email", value: email)
                }
                SettingsValueRow(
                    "Role",
                    value: user.adminRole == true
                        ? String(localized: "Administrator", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                        : String(localized: "User", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                )
                if let maxBitRate = user.maxBitRate {
                    SettingsValueRow("Max bitrate", value: "\(maxBitRate) kbps")
                }
            } header: {
                SettingsSectionHeader("Account Info")
            }
        }
    }

    private func securitySection(_ server: ServerSnapshot) -> some View {
        Section {
            if container?.serverState.needsSubsonicVerification == true {
                AccountVerificationRow(isPresentingSignIn: $showAccountVerification)
            }
            Button {
                showChangePassword = true
            } label: {
                SettingsRowLabel(title: "Change Password", systemImage: "lock", color: .orange)
            }
        } header: {
            SettingsSectionHeader("Security")
        }
    }

    private var sessionSection: some View {
        Section {
            SettingsActionRow("Sign Out", isDestructive: true) {
                showLogoutConfirm = true
            }
        }
    }

    private func loadUser() async {
        user = nil
        statusMessage = nil
        guard let container, let server else { return }
        do {
            let client = try await container.serverService.makeSwiftSonicClient()
            let loadedUser = try await client.getUser(username: server.username)
            guard !Task.isCancelled, self.server?.id == server.id else { return }
            user = loadedUser
        } catch {
            guard !Task.isCancelled, self.server?.id == server.id else { return }
            Logger.settings.error("Account info load failed: \(error.logSummary, privacy: .public)")
            statusMessage = String(localized: "Couldn’t load account info.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        }
    }
}

// MARK: - Sign out

struct AccountSignOutAlert: ViewModifier {
    @Binding var isPresented: Bool
    let onLoggedOut: () -> Void
    let onFailure: (String) -> Void
    @Environment(\.appContainer) private var container
    @Environment(AccountSheetPresentation.self) private var accountPresentation: AccountSheetPresentation?

    func body(content: Content) -> some View {
        content.lumaDestructiveAlert(
            String(localized: "Sign Out?", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
            isPresented: $isPresented,
            message: String(localized: "This removes saved servers, downloads, caches, Home pins, and local search history from this device. Settings and listening history are kept.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
            destructiveButtonTitle: String(localized: "Sign Out", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        ) {
            Task { await signOut() }
        }
    }

    private func signOut() async {
        guard let container else { return }
        do {
            try await container.logOutAndClearLocalData()
            if let accountPresentation, accountPresentation.destination != nil {
                accountPresentation.destination = nil
                return
            }
            onLoggedOut()
        } catch {
            Logger.settings.error("Sign out failed: \(error.logSummary, privacy: .public)")
            onFailure(error.localizedDescription)
        }
    }
}

// MARK: - Change password

private struct ChangePasswordSheet: View {
    let server: ServerSnapshot
    let serverService: any ServerServiceProtocol

    @Environment(\.dismiss) private var dismiss
    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var isSaving = false
    @State private var errorMessage: String?

    private var canSave: Bool {
        !newPassword.isEmpty
            && newPassword == confirmPassword
            && newPassword.count >= 4
            && !isSaving
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SettingsTextFieldRow(title: "New Password", systemImage: "lock.fill", color: .orange) {
                        SecureField(String(localized: "New Password", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), text: $newPassword)
                            .textContentType(.newPassword)
                    }
                    SettingsTextFieldRow(title: "Confirm Password", systemImage: "checkmark.shield.fill", color: .green) {
                        SecureField(String(localized: "Confirm Password", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), text: $confirmPassword)
                            .textContentType(.newPassword)
                    }
                } footer: {
                    Text(String(localized: "The new password is sent to the server, then saved in the Keychain on this device.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                            .font(.footnote)
                    }
                }
            }
            .formStyle(.grouped)
            .modifier(SettingsSubpageStyle())
            .navigationTitle(String(localized: "Change Password", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    LumaToolbarCancelButton { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        LumaToolbarConfirmButton(title: "Save", isEnabled: canSave) {
                            Task { await save() }
                        }
                    }
                }
            }
        }
    }

    private func save() async {
        guard newPassword == confirmPassword else {
            errorMessage = String(localized: "Passwords do not match.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
            return
        }
        isSaving = true
        defer { isSaving = false }
        do {
            let headers = (try? await serverService.activeCredentials())?.customHeaders ?? [:]
            let client = try await serverService.makeSwiftSonicClient()
            try await client.changePassword(username: server.username, newPassword: newPassword)
            try await serverService.updateServer(
                id: server.id,
                displayName: server.displayName,
                baseURL: server.baseURL,
                username: server.username,
                password: newPassword,
                customHeaders: headers
            )
            dismiss()
        } catch {
            Logger.settings.error("Change password failed: \(error.logSummary, privacy: .public)")
            errorMessage = error.localizedDescription
        }
    }
}
