// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

// MARK: - CustomHeaderRowView

/// Editor for one custom HTTP header: a name field, a masked value field with reveal, copy and
/// remove controls, and inline warnings when either part breaks the HTTP header grammar.
struct CustomHeaderRowView: View {
    @Binding var key: String
    @Binding var value: String
    let onRemove: () -> Void

    @State private var showsPlainValue: Bool = false
    @State private var copyConfirmed: Bool = false
    @State private var copyResetTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            caption(String(localized: "Header name", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            nameField

            caption(valueTitle)
                .padding(.top, LumaSpacing.xs)
            valueRow

            grammarWarnings
        }
        .labelsHidden()
        .padding(.vertical, LumaSpacing.xs)
        .onDisappear(perform: clearTransientState)
    }

    // MARK: Fields

    private var nameField: some View {
        TextField("e.g. CF-Access-Client-Id", text: $key)
            .textFieldStyle(.roundedBorder)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
    }

    private var valueRow: some View {
        HStack(spacing: 0) {
            maskableValueField
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            revealToggle
            copyControl
            removeControl
        }
    }

    @ViewBuilder
    private var maskableValueField: some View {
        if showsPlainValue {
            TextField(valueTitle, text: $value)
                .textInputAutocapitalization(.never)
        } else {
            SecureField(valueTitle, text: $value)
        }
    }

    private var valueTitle: String {
        String(localized: "Value", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }

    // MARK: Controls

    private var revealToggle: some View {
        Button {
            showsPlainValue.toggle()
        } label: {
            animatedSymbol(
                showsPlainValue ? "eye.slash" : "eye",
                color: showsPlainValue ? LumaColors.accent : LumaColors.SemanticLabel.tertiary
            )
        }
        .buttonStyle(.plain)
        .animation(.easeInOut(duration: 0.15), value: showsPlainValue)
    }

    private var copyControl: some View {
        Button(action: copyValue) {
            animatedSymbol(
                copyConfirmed ? "checkmark" : "doc.on.doc",
                color: value.isEmpty ? LumaColors.SemanticLabel.tertiary : LumaColors.accent
            )
        }
        .buttonStyle(.plain)
        .disabled(value.isEmpty)
        .animation(.easeInOut(duration: 0.15), value: copyConfirmed)
    }

    private var removeControl: some View {
        Button(role: .destructive) {
            onRemove()
        } label: {
            Image(systemName: "minus.circle.fill")
                .foregroundStyle(.red)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
    }

    /// 44-pt tappable symbol that cross-fades when its name changes.
    private func animatedSymbol(_ systemName: String, color: Color) -> some View {
        Image(systemName: systemName)
            .foregroundStyle(color)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: 44, height: 44)
    }

    // MARK: Validation

    @ViewBuilder
    private var grammarWarnings: some View {
        if !key.isEmpty, !HeaderValidator.isValidName(key) {
            warning(Text("Name '\(key)' contains characters not allowed by RFC 7230."))
        }
        if !value.isEmpty, !HeaderValidator.isValidValue(value) {
            warning(Text("Value contains CR, LF, or NUL — not allowed in HTTP headers."))
        }
    }

    private func caption(_ title: String) -> some View {
        Text(title)
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private func warning(_ message: Text) -> some View {
        message
            .font(.footnote)
            .foregroundStyle(.red)
    }

    // MARK: Actions

    private func copyValue() {
        PlatformPasteboard.copy(value)
        copyResetTask?.cancel()
        copyConfirmed = true
        copyResetTask = Task {
            try? await Task.sleep(for: .seconds(1.5))
            if Task.isCancelled { return }
            copyConfirmed = false
        }
    }

    private func clearTransientState() {
        showsPlainValue = false
        copyResetTask?.cancel()
    }
}
