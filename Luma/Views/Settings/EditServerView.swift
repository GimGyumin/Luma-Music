// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import UIKit

/// Settings screen for changing the address, sign-in and custom headers of a saved server.
/// While there are unsaved edits, the back button asks before throwing them away.
struct EditServerView: View {
    @Bindable var viewModel: EditServerViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var isConfirmingDiscard = false
    @State private var revealsPassword = false

    /// True while leaving would lose edits; the custom back button replaces the system one then.
    private var hasPendingEdits: Bool { viewModel.hasUnsavedChanges }

    var body: some View {
        Group {
            if viewModel.isLoadingCredentials {
                loadingPlaceholder
            } else {
                editorForm
            }
        }
        .navigationTitle("Server Configuration")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(hasPendingEdits)
        .toolbar { discardToolbar }
        .alert("Discard Changes?", isPresented: $isConfirmingDiscard) {
            Button(role: .destructive) { dismiss() } label: { Text("Discard") }
            Button(role: .cancel) {} label: { Text("Keep Editing") }
        } message: {
            Text("Your unsaved changes will be lost.")
        }
        .task { await viewModel.loadCredentials() }
    }

    private var loadingPlaceholder: some View {
        ProgressView()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Toolbar (iOS only)

    /// Replaces the system back button only while there is something to discard.
    @ToolbarContentBuilder
    private var discardToolbar: some ToolbarContent {
        if hasPendingEdits {
            ToolbarItem(placement: .cancellationAction) {
                Button {
                    isConfirmingDiscard = true
                } label: {
                    Image(systemName: "chevron.backward").fontWeight(.semibold)
                }
                .accessibilityLabel("Back")
            }
        }
    }

    // MARK: - Form

    private var editorForm: some View {
        Form {
            addressSection
            signInSection
            failureSection
            headersSection
        }
        .formStyle(.grouped)
        .modifier(SettingsSubpageStyle())
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) { saveBar }
    }

    private var isSaveDisabled: Bool {
        viewModel.isSaving || !viewModel.canSave
    }

    private var saveBar: some View {
        Button(action: submit) {
            saveButtonLabel
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
        }
        .lumaGlassAction(prominent: true)
        .controlSize(.large)
        .disabled(isSaveDisabled)
        .padding(.horizontal)
        .padding(.vertical, LumaSpacing.m)
    }

    @ViewBuilder
    private var saveButtonLabel: some View {
        if viewModel.isSaving {
            ProgressView()
        } else {
            Label("Save Changes", systemImage: "checkmark")
        }
    }

    private var addressSection: some View {
        Section {
            LabeledContent("Address") {
                TextField("https://music.example.com", text: $viewModel.serverURL)
                    .textContentType(.URL)
                    .keyboardType(.URL)
                    .trailingPlainEntry()
            }
            addressFormatHint
            plainHTTPWarning
        } header: {
            SettingsSectionHeader("Connection and sign-in")
        } footer: {
            ContextualGuideNote(guide: .serverConnection, message: serverAddressGuidance)
        }
    }

    private var serverAddressGuidance: String {
        String(localized: "Enter the OpenSubsonic server address without /rest. Navidrome and compatible servers use the account credentials you enter below.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }

    private var signInSection: some View {
        Section("Credentials") {
            LabeledContent("Username") {
                TextField("Username", text: $viewModel.username)
                    .textContentType(.username)
                    .trailingPlainEntry()
            }

            LabeledContent { passwordRow } label: { Text("Password") }
        }
    }

    private var passwordRow: some View {
        HStack(spacing: 8) {
            secretField
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)

            Button {
                revealsPassword.toggle()
            } label: {
                Image(systemName: revealsPassword ? "eye.slash" : "eye")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(revealButtonLabel)
        }
    }

    private var revealButtonLabel: Text {
        revealsPassword ? Text("Hide password") : Text("Show password")
    }

    /// The password as plain text while revealed, otherwise masked.
    @ViewBuilder
    private var secretField: some View {
        if revealsPassword {
            TextField("Password", text: $viewModel.password)
                .textContentType(.password)
                .plainEntry()
        } else {
            SecureField("Password", text: $viewModel.password)
                .textContentType(.password)
        }
    }

    /// Plain-HTTP addresses get a reminder that traffic is not encrypted.
    @ViewBuilder
    private var plainHTTPWarning: some View {
        if viewModel.isHTTP {
            Label("Unencrypted connection — make sure you are on a trusted network.", systemImage: "exclamationmark.triangle")
                .footnoteTint(.orange)
        }
    }

    /// An unparsable address is reported right under the field instead of in the error section.
    @ViewBuilder
    private var addressFormatHint: some View {
        if viewModel.connectionError == .invalidURL {
            Text("Enter a valid URL, including http:// or https://")
                .footnoteTint(.red)
        }
    }

    /// Connection failures other than a bad address, then any save failure.
    @ViewBuilder
    private var failureSection: some View {
        if let failure = viewModel.connectionError, failure != .invalidURL {
            Section {
                ConnectionErrorView(error: failure)
                    .padding(.vertical, LumaSpacing.xs)
            }
        }
        if let message = viewModel.saveError {
            Section {
                Text(message)
                    .footnoteTint(.red)
            }
        }
    }

    private var headersSection: some View {
        Section {
            DisclosureGroup {
                ForEach($viewModel.customHeaders) { $row in
                    CustomHeaderRowView(key: $row.key, value: $row.value) {
                        viewModel.removeCustomHeader(id: row.id)
                    }
                }
                Button("Add Header", systemImage: "plus") { viewModel.addCustomHeader() }
            } label: {
                SettingsRowLabel(title: "Custom Headers", systemImage: "curlybraces", color: .gray)
            }
        } header: {
            SettingsSectionHeader("Advanced")
        } footer: {
            Text("Optional headers sent with every request — useful for Cloudflare Access or other reverse-proxy authentication.")
                .font(.footnote)
        }
    }

    // MARK: - Actions

    /// Saves, then leaves the screen once the save went through with nothing left unsaved.
    private func submit() {
        // Drop the keyboard first; otherwise the Password AutoFill "Save Password" sheet can
        // appear over this form and leave the UI unresponsive.
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        Task {
            await viewModel.save()
            let succeeded = viewModel.connectionError == nil && viewModel.saveError == nil
            if succeeded, !viewModel.hasUnsavedChanges {
                dismiss()
            }
        }
    }
}

// MARK: - Field styling

fileprivate extension View {
    /// Text entry for addresses, user names and secrets: no autocorrection, no capitalization.
    func plainEntry() -> some View {
        autocorrectionDisabled()
            .textInputAutocapitalization(.never)
    }

    /// `plainEntry()` for a field whose text sits at the trailing edge of its row.
    func trailingPlainEntry() -> some View {
        multilineTextAlignment(.trailing)
            .plainEntry()
    }

    /// Footnote-sized text in the given colour, used for hints and errors on this screen.
    func footnoteTint<Style: ShapeStyle>(_ style: Style) -> some View {
        font(.footnote)
            .foregroundStyle(style)
    }
}

// MARK: - Navigation destination wrapper

/// Creates the view model once per navigation push and keeps it alive for the screen.
struct EditServerDestinationView: View {
    let server: ServerSnapshot
    let serverService: any ServerServiceProtocol
    @State private var editorModel: EditServerViewModel

    init(server snapshot: ServerSnapshot, serverService service: any ServerServiceProtocol) {
        server = snapshot
        serverService = service
        _editorModel = State(initialValue: EditServerViewModel(server: snapshot, serverService: service))
    }

    var body: some View {
        EditServerView(viewModel: editorModel)
    }
}
