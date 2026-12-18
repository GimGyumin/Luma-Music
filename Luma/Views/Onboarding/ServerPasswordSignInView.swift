// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Sheet form of the password sign-in. Used both when Keychain lost the
/// password and when a Quick Connect account verifies itself for Subsonic.
struct ServerPasswordSignInSheet: View {
    let server: ServerSnapshot
    let serverService: any ServerServiceProtocol
    let onFinish: () -> Void

    var body: some View {
        // The sheet needs its own navigation bar to host the system X.
        NavigationStack {
            ServerPasswordSignInView(
                server: server,
                serverService: serverService,
                isSheet: true,
                onClose: onFinish,
                onConnected: onFinish
            )
        }
        .presentationSizing(.form)
        .presentationDragIndicator(.hidden)
    }
}

struct ServerPasswordSignInView: View {
    let server: ServerSnapshot
    let serverService: any ServerServiceProtocol
    let isSheet: Bool
    let onClose: () -> Void
    let onConnected: () -> Void

    @Environment(\.locale) private var locale
    @FocusState private var isPasswordFocused: Bool
    @State private var password = ""
    @State private var isSigningIn = false
    @State private var showsPasswordHelp = false
    @State private var errorMessage: String?

    private var canSignIn: Bool { !password.isEmpty && !isSigningIn }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    LumaSignInLogo(size: 72)
                        .opacity(isSigningIn ? 0 : 1)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 16)

                    VStack(alignment: .leading, spacing: 8) {
                        Text(text("Server Password"))
                            .font(.title.bold())
                            .accessibilityAddTraits(.isHeader)
                        Text(text("Enter your server password again to reconnect."))
                            .foregroundStyle(.secondary)
                    }

                    credentials

                    Button(text("Forgot Password?")) { showsPasswordHelp = true }
                        .disabled(isSigningIn)

                    Button(action: signIn) {
                        HStack(spacing: 8) {
                            if isSigningIn { ProgressView().tint(.secondary) }
                            Text(isSigningIn ? text("Signing In…") : text("Sign In"))
                        }
                    }
                    .buttonStyle(SetupPrimaryButtonStyle(isCapsule: true))
                    .disabled(!canSignIn)
                    .accessibilityIdentifier("luma.account.password.sign-in")
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 32)
                .frame(maxWidth: 500)
                .frame(maxWidth: .infinity)
            }
        }
        .background { SetupBackground() }
        .tint(LumaColors.controlAccent)
        .interactiveDismissDisabled(isSigningIn)
        // Standard bar: X in a sheet, the system back button when pushed in
        // onboarding (`onClose` there is the same pop).
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(isSigningIn)
        .toolbar {
            if isSheet {
                ToolbarItem(placement: .cancellationAction) {
                    LumaToolbarCloseButton { onClose() }
                        .accessibilityLabel(text("Close"))
                        .accessibilityIdentifier("luma.account.password.close")
                        .disabled(isSigningIn)
                }
            }
        }
        .alert(text("Forgot Password?"), isPresented: $showsPasswordHelp) {
            Button(text("OK")) {}
        } message: {
            Text(text("Ask your server administrator to reset your password."))
        }
        .alert(text("Unable to Sign In"), isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button(text("OK")) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var credentials: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(server.username)
                .textSelection(.enabled)
                .accessibilityLabel(Text(text("Username")))
                .accessibilityValue(Text(server.username))
                .accessibilityIdentifier("luma.account.password.username")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            Divider().padding(.leading, 16)
            SecureField(text("Password"), text: $password)
                .textContentType(.password)
                .focused($isPasswordFocused)
                .submitLabel(.go)
                .onSubmit(signIn)
                .disabled(isSigningIn)
                .accessibilityIdentifier("luma.account.password.field")
                .padding(16)
        }
        .background(PlatformColors.secondarySystemBackground, in: RoundedRectangle(cornerRadius: 16))
    }

    private func signIn() {
        guard canSignIn else { return }
        let submittedPassword = password
        isPasswordFocused = false
        isSigningIn = true
        Task {
            defer { isSigningIn = false }
            do {
                try await serverService.restorePassword(submittedPassword, for: server)
                if let serverURL = URL(string: server.baseURL) {
                    await PasswordAutoFillOffer.saveAfterSuccessfulLogin(
                        serverURL: serverURL, username: server.username, password: submittedPassword
                    )
                }
                guard serverService.state.authenticatedAccountID == server.id else { return }
                password = ""
                onConnected()
            } catch is CancellationError {
                return
            } catch let error as ConnectionTestError {
                errorMessage = error.presentation.description
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func text(_ key: String.LocalizationValue) -> String {
        String(localized: key, bundle: AppUILanguage.localizationBundle(for: locale), locale: locale)
    }
}
