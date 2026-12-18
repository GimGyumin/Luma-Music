// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

// MARK: - ViewModel

/// Mirrors the stored external providers and writes every change straight back to the store.
@Observable
@MainActor
final class ExternalProvidersSettingsViewModel {
    private let providerStore: ExternalProvidersStore
    private(set) var providers = [ExternalReleaseProvider]()

    init(store: ExternalProvidersStore) {
        providerStore = store
        providers = providerStore.load()
    }

    /// Updates a provider that is already listed, otherwise appends it.
    func save(_ provider: ExternalReleaseProvider) {
        let isKnown = providers.contains { $0.id == provider.id }
        if isKnown {
            providerStore.update(provider)
        } else {
            providerStore.add(provider)
        }
        reloadFromStore()
    }

    func delete(_ provider: ExternalReleaseProvider) {
        let removedID = provider.id
        providerStore.remove(id: removedID)
        reloadFromStore()
    }

    private func reloadFromStore() {
        providers = providerStore.load()
    }
}

// MARK: - View

struct ExternalProvidersSettingsView: View {
    @Environment(\.appContainer) private var container
    @Environment(\.dismiss) private var dismiss
    @State private var model: ExternalProvidersSettingsViewModel?
    @State private var isAddingProvider = false
    @State private var providerBeingEdited: ExternalReleaseProvider?
    @AppStorage(IntegrationIntroPreference.externalAppsKey) private var hasSeenIntro = false

    private func text(_ key: String.LocalizationValue) -> String {
        String(localized: key, bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }

    var body: some View {
        Group {
            if !hasSeenIntro {
                introSplash
            } else if let model {
                content(vm: model)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(hasSeenIntro ? text("External Apps") : text("Get Started with External Apps"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if hasSeenIntro {
                ToolbarItem(placement: .primaryAction) {
                    Button(action: { isAddingProvider = true }) {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel(text("Add Provider"))
                }
            }
        }
        .sheet(isPresented: $isAddingProvider) {
            if let model {
                NavigationStack {
                    ExternalProviderEditView(mode: .new) { model.save($0) }
                }
            }
        }
        .sheet(item: $providerBeingEdited) { edited in
            if let model {
                NavigationStack {
                    ExternalProviderEditView(mode: .edit(edited), onSave: { model.save($0) }) {
                        model.delete(edited)
                    }
                }
            }
        }
        .onAppear {
            guard model == nil, let store = container?.externalProvidersStore else { return }
            model = ExternalProvidersSettingsViewModel(store: store)
        }
    }

    /// First-run explanation shown until the person taps Get Started.
    private var introSplash: some View {
        LumaSplashView(
            title: text("Get Started with External Apps"),
            summary: text("Choose where Luma opens releases, or add a custom search link."),
            icon: "arrow.up.forward.square.fill",
            accent: .orange,
            features: [
                .init(icon: "square.on.square", title: text("Open releases in another app"),
                      detail: text("Choose a service when you browse a new release.")),
                .init(icon: "link", title: text("Add your own provider"),
                      detail: text("Use a search link for the service you prefer."))
            ],
            footnote: nil,
            buttonTitle: text("Get Started"),
            buttonIdentifier: "externalApps.getStarted.continue",
            onContinue: { hasSeenIntro = true }
        )
        .accessibilityIdentifier("externalApps.getStarted")
    }

    @ViewBuilder
    private func content(vm model: ExternalProvidersSettingsViewModel) -> some View {
        if model.providers.isEmpty {
            ContentUnavailableView(label: {
                Label(text("No Providers Configured"), systemImage: "arrow.up.forward.square")
            }, description: {
                Text(text("Add a custom search provider to open releases in your service of choice. Without a provider, releases fall back to ListenBrainz."))
            }, actions: {
                Button(text("Add Provider")) { isAddingProvider = true }
                    .buttonStyle(.borderedProminent)
            })
        } else {
            List {
                Section {
                    ForEach(model.providers) { entry in
                        providerRow(entry, in: model)
                    }
                    .onDelete { offsets in
                        offsets.forEach { model.delete(model.providers[$0]) }
                    }
                } footer: {
                    Text(text("URL template must contain %s — replaced by \"Artist Album\" when opening a release."))
                }

                Section {
                    Button(action: { isAddingProvider = true }) {
                        Label {
                            Text(text("Add Provider"))
                        } icon: {
                            SettingsIcon(systemImage: "plus", color: .blue)
                        }
                    }
                }
            }
            .modifier(SettingsSubpageStyle())
            .listStyle(.insetGrouped)
        }
    }

    /// One provider: tapping opens the editor, the context menu offers edit and delete.
    private func providerRow(_ entry: ExternalReleaseProvider, in model: ExternalProvidersSettingsViewModel) -> some View {
        Button(action: { providerBeingEdited = entry }) {
            Label {
                HStack {
                    Text(entry.name)
                        .foregroundStyle(.primary)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            } icon: {
                SettingsIcon(systemImage: "magnifyingglass", color: .orange)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(text("Edit")) { providerBeingEdited = entry }
            Button(text("Delete"), role: .destructive) { model.delete(entry) }
        }
    }
}
