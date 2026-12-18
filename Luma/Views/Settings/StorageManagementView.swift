// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Combine
import SwiftUI

/// What Luma keeps on this device, how much room it takes, and how to free it. Modeled on
/// Settings > General > iPhone Storage.
struct StorageManagementView: View {
    @Environment(\.appContainer) private var container
    @State private var viewModel: StorageManagementViewModel?
    @State private var categoryToClear: StorageCategorySnapshot?
    @State private var confirmsReset = false
    @AppStorage(BulkArtworkPreference.key) private var autoDownloadFullCovers = false

    var body: some View {
        Group {
            if let viewModel {
                sections(viewModel)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(String(localized: "Storage", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard viewModel == nil, let container else { return }
            let model = StorageManagementViewModel(
                storageService: container.storageManagementService,
                onResetAll: { await container.resetCachesAndAppSettings() }
            )
            viewModel = model
            await model.refresh()
        }
        .onAppear { Task { await viewModel?.refresh() } }
        .refreshable { await viewModel?.refresh() }
        .onChange(of: autoDownloadFullCovers) { _, enabled in setAutomaticCoverDownloads(enabled) }
        .onReceive(
            NotificationCenter.default.publisher(for: .lumaDownloadCompleted)
                .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
        ) { _ in
            Task { await viewModel?.refresh() }
        }
        .confirmationDialog(
            String(localized: "Clear this data?", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
            isPresented: Binding(get: { categoryToClear != nil }, set: { if !$0 { categoryToClear = nil } }),
            titleVisibility: .visible,
            presenting: categoryToClear
        ) { category in
            Button(String(localized: "Clear", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), role: .destructive) {
                Task { await viewModel?.clear(category.kind) }
            }
            Button(String(localized: "Cancel", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), role: .cancel) {}
        } message: { category in
            Text(category.title)
        }
        .confirmationDialog(
            String(localized: "Reset all cache and settings?", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
            isPresented: $confirmsReset,
            titleVisibility: .visible
        ) {
            Button(String(localized: "Reset", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), role: .destructive) {
                Task { await viewModel?.resetCachesAndSettings() }
            }
            Button(String(localized: "Cancel", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), role: .cancel) {}
        } message: {
            Text(String(localized: "Clears temporary caches and restores streaming, playback, cache, and lyrics preferences to defaults. Offline downloads and your server sign-in are not removed.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        }
    }

    private func sections(_ model: StorageManagementViewModel) -> some View {
        List {
            usageSection(model)
            downloadedMusicSection
            if model.reclaimableAudioBytes > 0 { recommendationSection(model) }
            categoriesSection(model)
            if let covers = container?.albumCoverPreloadService { albumCoversSection(covers) }
            resetSection(model)
        }
        .modifier(SettingsSubpageStyle())
        .listStyle(.insetGrouped)
    }

    // MARK: - Sections

    private func usageSection(_ model: StorageManagementViewModel) -> some View {
        Section {
            StorageUsageSummary(
                categories: model.categories.filter { $0.byteCount > 0 },
                totalBytes: model.totalBytes,
                totalLabel: model.totalFormatted,
                isLoading: model.isLoading
            )
        } footer: {
            Text(String(localized: "Manage cached data used by Luma on this device.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        }
    }

    private var downloadedMusicSection: some View {
        Section {
            SettingsNavigationRow("Downloaded Music") { DownloadedMusicManagementView() }
        } header: {
            SettingsSectionHeader("Music")
        } footer: {
            SettingsSectionFooter("Review songs by artist or album and remove music you no longer need on this device.")
        }
    }

    private func recommendationSection(_ model: StorageManagementViewModel) -> some View {
        Section(String(localized: "Recommendations", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)) {
            Button {
                categoryToClear = model.categories.first { $0.kind == .audioCache }
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(String(localized: "Clear automatic music storage", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                        Text(ByteCountFormatter.string(fromByteCount: model.reclaimableAudioBytes, countStyle: .file))
                            .foregroundStyle(.secondary).monospacedDigit()
                        Text(String(localized: "Saved music is kept. Other tracks can be streamed again.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } icon: {
                    SettingsIcon(systemImage: "music.note", color: .red)
                }
            }
            .disabled(model.clearingKind != nil)
        }
    }

    private func categoriesSection(_ model: StorageManagementViewModel) -> some View {
        Section {
            ForEach(model.sortedCategories) { category in
                NavigationLink { categoryPage(category, model: model) } label: { StorageCategoryRow(category: category) }
            }
        } header: {
            HStack {
                Text(String(localized: "Categories", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                Spacer()
                Menu {
                    Button(String(localized: "Largest first", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)) { model.largestFirst = true }
                    Button(String(localized: "Smallest first", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)) { model.largestFirst = false }
                } label: {
                    Label(String(localized: "Size", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), systemImage: "arrow.up.arrow.down")
                }
                .textCase(nil)
            }
        }
    }

    private func resetSection(_ model: StorageManagementViewModel) -> some View {
        Section {
            Button(role: .destructive) { confirmsReset = true } label: {
                Label {
                    HStack(spacing: LumaSpacing.s) {
                        Text(String(localized: "Clear All Cache & Reset Settings", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                        if model.isResettingAll { ProgressView().scaleEffect(0.85) }
                    }
                } icon: {
                    SettingsIcon(systemImage: "trash.fill", color: .red)
                }
            }
            .disabled(model.isResettingAll)
        } footer: {
            Text(String(localized: "Removes temporary caches and resets app preferences. Does not delete offline downloads or remove your server account.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        }
    }

    /// The music cache has its own controls; every other category only offers Clear.
    private func categoryPage(_ category: StorageCategorySnapshot, model: StorageManagementViewModel) -> some View {
        Form {
            Section {
                LabeledContent(String(localized: "Size", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), value: category.formattedSize)
                if let count = category.itemCount {
                    LabeledContent(String(localized: "Items", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), value: count.formatted())
                }
            }
            if category.kind == .audioCache {
                CacheSectionView()
            } else {
                Section {
                    Button(String(localized: "Clear", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), role: .destructive) { categoryToClear = category }
                        .disabled(model.clearingKind != nil || category.byteCount == 0)
                }
            }
        }
        .formStyle(.grouped)
        .modifier(SettingsSubpageStyle())
        .navigationTitle(category.title)
    }

    // MARK: - Album covers

    private func albumCoversSection(_ covers: AlbumCoverPreloadService) -> some View {
        let state = covers.state
        return Section {
            Toggle(isOn: $autoDownloadFullCovers) {
                Text(String(localized: "Automatically download all covers", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            }
            if !state.isComplete { coverDownloadRow(covers) }
            if let title = state.colorPreparationTitle { coverNote(Text(title)) }
            if let error = state.errorMessage { coverNote(Text(error)) }
            if !state.isResolvingInventory, state.libraryTotal > 0 {
                coverNote(Text("\(state.availableCompleted) / \(state.libraryTotal)").monospacedDigit())
            }
            if state.failed > 0 {
                coverNote(Text(String(localized: "\(state.failed) covers failed", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)))
            }
        } header: {
            Text(String(localized: "Album Covers", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        } footer: {
            Text(String(localized: "Covers you view load as needed. Downloading the whole library uses additional storage and network data.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        }
    }

    private func coverNote(_ text: Text) -> some View {
        text.font(.caption).foregroundStyle(.secondary)
    }

    private func coverDownloadRow(_ covers: AlbumCoverPreloadService) -> some View {
        HStack(spacing: LumaSpacing.m) {
            SettingsIcon(systemImage: "photo.on.rectangle.angled", color: .indigo)
            VStack(alignment: .leading, spacing: 3) {
                Text(String(localized: "Download all album covers", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                    .font(.body)
                Text(String(localized: "Store high-resolution artwork for your whole library.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: LumaSpacing.s)
            coverDownloadStatus(covers)
        }
        .padding(.vertical, 2)
    }

    /// A button until the download starts, a spinner while its size is unknown, then a bar.
    @ViewBuilder
    private func coverDownloadStatus(_ covers: AlbumCoverPreloadService) -> some View {
        let state = covers.state
        if state.colorPreparationTitle != nil {
            ProgressView()
        } else if !state.isDownloading {
            Button(String(localized: "Download", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)) { downloadAllCovers(covers) }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderless)
        } else if state.isResolvingInventory || state.libraryTotal == 0 {
            ProgressView()
        } else {
            ProgressView(value: state.fraction).frame(width: 48)
        }
    }

    private func downloadAllCovers(_ covers: AlbumCoverPreloadService) {
        Task {
            await covers.downloadAllCovers()
            await viewModel?.refresh()
        }
    }

    private func setAutomaticCoverDownloads(_ enabled: Bool) {
        guard let covers = container?.albumCoverPreloadService else { return }
        if enabled { downloadAllCovers(covers) } else { covers.pauseAutomaticDownloads() }
    }
}

// MARK: - Usage summary

/// Total size, a bar split by category and its legend. Empty categories are left out by the caller.
private struct StorageUsageSummary: View {
    let categories: [StorageCategorySnapshot]
    let totalBytes: Int64
    let totalLabel: String
    let isLoading: Bool

    private static let segmentGap: CGFloat = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(verbatim: LumaAppIdentity.bundleDisplayName).font(.title3)
                Spacer()
                if isLoading {
                    ProgressView()
                } else {
                    Text(totalLabel).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            bar
            legend
        }
        .padding(.vertical, 12)
    }

    private var bar: some View {
        GeometryReader { geometry in
            let gaps = Self.segmentGap * CGFloat(max(0, categories.count - 1))
            let pointsPerByte = (geometry.size.width - gaps) / CGFloat(max(1, totalBytes))
            HStack(spacing: Self.segmentGap) {
                ForEach(categories) { category in
                    Rectangle()
                        .fill(category.storageColor)
                        .frame(width: max(0, pointsPerByte * CGFloat(category.byteCount)))
                }
            }
        }
        .frame(height: 24)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: LumaAppIdentity.bundleDisplayName))
        .accessibilityValue(Text(totalLabel))
    }

    private var legend: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), alignment: .leading)], alignment: .leading, spacing: 10) {
            ForEach(categories) { category in
                Label {
                    Text(category.title).font(.caption).foregroundStyle(.secondary)
                } icon: {
                    Circle().fill(category.storageColor).frame(width: 9, height: 9)
                }
            }
        }
    }
}

// MARK: - Category row

private struct StorageCategoryRow: View {
    let category: StorageCategorySnapshot

    var body: some View {
        HStack(spacing: LumaSpacing.m) {
            icon
            VStack(alignment: .leading, spacing: 3) {
                Text(category.title).font(.body)
                if let subtitle = category.subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                if let itemCountLabel {
                    Text(itemCountLabel).font(.caption2).foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: LumaSpacing.s)
            Text(category.formattedSize)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.vertical, 2)
    }

    private var icon: SettingsIcon {
        switch category.kind {
        case .audioCache: SettingsIcon(systemImage: "waveform", color: .green)
        case .lyrics: SettingsIcon(systemImage: "music.note.list", color: .teal)
        case .artwork: SettingsIcon(systemImage: "photo.on.rectangle.angled", color: .purple)
        case .descriptions: SettingsIcon(systemImage: "text.book.closed", color: .orange)
        case .translations: SettingsIcon(systemImage: "character.book.closed", color: .blue)
        case .discover: SettingsIcon(systemImage: "sparkles", color: .pink)
        case .downloads: SettingsIcon(systemImage: "arrow.down.circle.fill", color: .lumaAccent)
        }
    }

    /// Only music and lyrics have a count that means something to the listener.
    private var itemCountLabel: String? {
        guard let count = category.itemCount else { return nil }
        return switch category.kind {
        case .audioCache, .downloads:
            String(localized: "\(count) items", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case .lyrics:
            String(localized: "\(count) songs", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        default:
            nil
        }
    }
}

private extension StorageCategorySnapshot {
    /// Color of the category in the usage bar.
    var storageColor: Color {
        switch kind {
        case .audioCache, .downloads: .red
        case .artwork: .orange
        case .lyrics: .yellow
        case .translations: .green
        case .descriptions: .cyan
        case .discover: .purple
        }
    }
}
