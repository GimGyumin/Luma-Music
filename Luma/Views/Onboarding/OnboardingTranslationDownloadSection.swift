// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import Translation

struct TranslationDownloadLanguages: Hashable {
    var source: Locale.Language
    var target: Locale.Language
}

struct OnboardingTranslationDownloadSection: View {
    private enum Status {
        case checking, available, requested, installed, unsupported, failed
    }

    private struct AvailabilityRequest: Equatable {
        let selection: TranslationDownloadLanguages?
        let scenePhase: ScenePhase
    }

    @Binding var selection: TranslationDownloadLanguages?
    let onEditLanguages: (TranslationDownloadLanguages, [Locale.Language]) -> Void
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @State private var status: Status = .checking
    @State private var supportedLanguages: [Locale.Language]?
    @State private var configuration: TranslationSession.Configuration?

    var body: some View {
        Section {
            if let supportedLanguages, supportedLanguages.count < 2 {
                Text(text("This device cannot download these translation languages."))
                    .foregroundStyle(.secondary)
            } else if let selection, let supportedLanguages {
                languageActions(selection, available: supportedLanguages)
            } else {
                ProgressView()
            }
            if let statusMessage, supportedLanguages?.count ?? 0 >= 2 {
                Text(statusMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text(text("Apple Translation"))
                .accessibilityIdentifier("onboarding.translation.title")
        }
        .onChange(of: selection) {
            status = .checking
        }
        .task {
            let languages = await LanguageAvailability().supportedLanguages
            guard !Task.isCancelled else { return }
            supportedLanguages = languages.sorted { languageName($0) < languageName($1) }
            if let selection, languages.contains(selection.source), languages.contains(selection.target) { return }
            guard let source = languages.first(where: { $0.minimalIdentifier == "en" }) ?? languages.first,
                  let target = languages.first(where: { $0.minimalIdentifier == "ko" && $0 != source })
                    ?? languages.first(where: { $0 != source }) else { return }
            selection = TranslationDownloadLanguages(source: source, target: target)
        }
        .task(id: AvailabilityRequest(selection: selection, scenePhase: scenePhase)) {
            guard let selection, scenePhase == .active, configuration == nil else { return }
            let availability = await languageAvailability(selection)
            guard !Task.isCancelled, configuration == nil, self.selection == selection else { return }
            switch availability {
            case .installed: status = .installed
            case .supported:
                if status != .requested && status != .failed { status = .available }
            case .unsupported: status = .unsupported
            @unknown default: break
            }
        }
        .translationTask(configuration) { session in
            guard let selection, configuration != nil else { return }
            defer { configuration = nil }
            do {
                try await session.prepareTranslation()
                let availability = await languageAvailability(selection)
                guard !Task.isCancelled else { return }
                // The system can return while a download is already in progress.
                status = availability == .installed ? .installed : .requested
            } catch {
                guard !Task.isCancelled else { return }
                status = .failed
            }
        }
    }

    @ViewBuilder
    private func languageActions(_ selection: TranslationDownloadLanguages, available: [Locale.Language]) -> some View {
        Button {
            onEditLanguages(selection, available)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(text("Translation Languages"))
                Text(verbatim: "\(languageName(selection.source)) → \(languageName(selection.target))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .disabled(configuration != nil)
        .accessibilityIdentifier("onboarding.translation.languages")

        if configuration != nil {
            ProgressView(text("Preparing Download…"))
        } else if status == .installed {
            Label(text("Translation languages are ready"), systemImage: "checkmark.circle")
        } else {
            Button {
                configuration = TranslationSession.Configuration(source: selection.source, target: selection.target)
            } label: {
                Label(text("Download Translation Languages"), systemImage: "arrow.down.circle")
            }
            .disabled(status == .checking || status == .unsupported)
            .accessibilityIdentifier("onboarding.translation.download")
        }
    }

    private var statusMessage: String? {
        switch status {
        case .checking, .available, .installed: nil
        case .requested: text("Apple Translation is preparing the languages in the background.")
        case .unsupported: text("This device cannot download these translation languages.")
        case .failed: text("The download didn’t finish. You can try again.")
        }
    }

    private func languageName(_ language: Locale.Language) -> String {
        locale.localizedString(forIdentifier: language.minimalIdentifier) ?? language.minimalIdentifier
    }

    private func languageAvailability(_ selection: TranslationDownloadLanguages) async -> LanguageAvailability.Status {
        await LanguageAvailability().status(from: selection.source, to: selection.target)
    }

    private func text(_ key: String.LocalizationValue) -> String {
        String(localized: key, bundle: AppUILanguage.localizationBundle(for: locale), locale: locale)
    }
}

struct OnboardingTranslationLanguagePicker: View {
    let languages: [Locale.Language]
    let onSelect: (TranslationDownloadLanguages) -> Void

    @Environment(\.locale) private var locale
    @State private var selection: TranslationDownloadLanguages

    /// Back (system button or swipe) leaves without applying; Done applies.
    init(languages: [Locale.Language], initialSelection: TranslationDownloadLanguages,
         onSelect: @escaping (TranslationDownloadLanguages) -> Void) {
        self.languages = languages
        self.onSelect = onSelect
        _selection = State(initialValue: initialSelection)
    }

    var body: some View {
        Form {
            Picker(text("Source Language"), selection: Binding(get: { selection.source }, set: { language in
                if language == selection.target { selection.target = selection.source }
                selection.source = language
            })) {
                options
            }
            .accessibilityIdentifier("onboarding.translation.source")

            Picker(text("Target Language"), selection: Binding(get: { selection.target }, set: { language in
                if language == selection.source { selection.source = selection.target }
                selection.target = language
            })) {
                options
            }
            .accessibilityIdentifier("onboarding.translation.target")
        }
        .pickerStyle(.menu)
        .navigationTitle(text("Translation Languages"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                LumaToolbarConfirmButton(title: "Done") { onSelect(selection) }
                    .accessibilityIdentifier("onboarding.translation.languages.done")
            }
        }
    }

    private var options: some View {
        ForEach(languages, id: \.self) { language in
            Text(locale.localizedString(forIdentifier: language.minimalIdentifier) ?? language.minimalIdentifier)
                .tag(language)
        }
    }

    private func text(_ key: String.LocalizationValue) -> String {
        String(localized: key, bundle: AppUILanguage.localizationBundle(for: locale), locale: locale)
    }
}
