// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Form for adding an external release provider or changing an existing one, with live
/// validation of the name and URL template and a preview of the generated link.
struct ExternalProviderEditView: View {

    enum Mode {
        case new
        case edit(ExternalReleaseProvider)

        var title: String {
            switch self {
            case .new:
                return ExternalProviderEditView.localized("New Provider")
            case .edit:
                return ExternalProviderEditView.localized("Edit Provider")
            }
        }

        /// Identity to keep when saving an edited provider; `nil` for a new one.
        var existingID: UUID? {
            guard case .edit(let original) = self else { return nil }
            return original.id
        }
    }

    let mode: Mode
    let onSave: (ExternalReleaseProvider) -> Void
    var onDelete: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var urlTemplate: String
    @State private var showingDeleteConfirm = false

    init(mode initialMode: Mode, onSave saveHandler: @escaping (ExternalReleaseProvider) -> Void, onDelete deleteHandler: (() -> Void)? = nil) {
        mode = initialMode
        onSave = saveHandler
        onDelete = deleteHandler

        var startingName = ""
        var startingTemplate = ""
        if case .edit(let original) = initialMode {
            startingName = original.name
            startingTemplate = original.urlTemplate
        }
        _name = State(initialValue: startingName)
        _urlTemplate = State(initialValue: startingTemplate)
    }

    // MARK: - Derived state

    /// `nil` while the template field is still empty, so no error shows before typing.
    private var urlValidation: ExternalReleaseProvider.ValidationResult? {
        urlTemplate.isEmpty ? nil : ExternalReleaseProvider.validate(urlTemplate: urlTemplate)
    }

    private var urlErrorMessage: String? {
        guard let verdict = urlValidation else { return nil }
        switch verdict {
        case .valid:
            return nil
        case .missingPlaceholder:
            return Self.localized("URL must contain a %s placeholder")
        case .multiplePlaceholders:
            return Self.localized("Only one %s placeholder is allowed")
        case .invalidScheme:
            return Self.localized("URL must start with http:// or https://")
        case .malformed:
            return Self.localized("URL is malformed")
        }
    }

    /// Link the current template would open for a sample album, shown once it validates.
    private var previewText: String? {
        guard urlValidation == .valid else { return nil }
        let draft = ExternalReleaseProvider(name: name, urlTemplate: urlTemplate)
        let sampleURL = draft.buildURL(artistName: "Daft Punk", albumTitle: "Random Access Memories")
        return sampleURL?.absoluteString
    }

    private var canSave: Bool {
        guard urlValidation == .valid else { return false }
        return ExternalReleaseProvider.validate(name: name)
    }

    private var showsNameError: Bool {
        !name.isEmpty && !ExternalReleaseProvider.validate(name: name)
    }

    private var offersDeletion: Bool {
        guard case .edit = mode else { return false }
        return onDelete != nil
    }

    // MARK: - Body

    var body: some View {
        Form {
            nameSection
            templateSection
            if offersDeletion {
                deleteSection
            }
        }
        .formStyle(.grouped)
        .modifier(SettingsSubpageStyle())
        .navigationTitle(mode.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                LumaToolbarCancelButton { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                LumaToolbarConfirmButton(title: "Save", isEnabled: canSave) {
                    saveProvider()
                }
            }
        }
        .confirmationDialog(
            String(format: Self.localized("Delete \"%@\"?"), name),
            isPresented: $showingDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button(Self.localized("Delete"), role: .destructive) {
                onDelete?()
                dismiss()
            }
            Button(Self.localized("Cancel"), role: .cancel) {}
        } message: {
            Text(Self.localized("This action cannot be undone."))
        }
    }

    // MARK: - Sections

    private var nameSection: some View {
        Section {
            SettingsTextFieldRow(title: "Name", systemImage: "textformat", color: .blue) {
                TextField(Self.localized("Name"), text: $name)
            }
            if showsNameError {
                inlineNote(Self.localized("Name must be 1-50 characters"), style: .red)
            }
        } header: {
            SettingsSectionHeader(verbatim: Self.localized("Provider Name"))
        }
    }

    private var templateSection: some View {
        Section {
            SettingsTextFieldRow(title: "URL Template", systemImage: "link", color: .orange) {
                TextField("https://example.com/search?q=%s", text: $urlTemplate, axis: .vertical)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
            }

            if let problem = urlErrorMessage {
                inlineNote(problem, style: .red)
            }

            if let example = previewText {
                inlineNote(String(format: Self.localized("Example: %@"), example), style: .secondary)
                    .lineLimit(3)
            }
        } header: {
            SettingsSectionHeader(verbatim: Self.localized("URL Template"))
        } footer: {
            Text(Self.localized("Use %s as a placeholder — replaced by \"Artist Album\" when opening a release."))
        }
    }

    private var deleteSection: some View {
        Section {
            Button(role: .destructive) {
                showingDeleteConfirm = true
            } label: {
                Label {
                    Text(Self.localized("Delete Provider"))
                } icon: {
                    SettingsIcon(systemImage: "trash.fill", color: .red)
                }
            }
        }
    }

    private func inlineNote<Style: ShapeStyle>(_ message: String, style: Style) -> some View {
        Text(message)
            .font(.caption)
            .foregroundStyle(style)
    }

    // MARK: - Actions

    /// Stores the trimmed values (keeping the original id when editing) and closes the form.
    private func saveProvider() {
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        let trimmedTemplate = urlTemplate.trimmingCharacters(in: .whitespaces)
        onSave(ExternalReleaseProvider(
            id: mode.existingID ?? UUID(),
            name: trimmedName,
            urlTemplate: trimmedTemplate
        ))
        dismiss()
    }

    fileprivate static func localized(_ key: String.LocalizationValue) -> String {
        String(localized: key, bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }
}
