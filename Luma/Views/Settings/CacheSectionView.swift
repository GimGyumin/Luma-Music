// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Combine
import OSLog
import SwiftUI

struct CacheSectionView: View {
    @Environment(\.appContainer) private var container
    @State private var reclaimableByteCount: Int64 = 0
    @State private var cachedTrackTotal = 0
    @State private var clearInProgress = false
    @State private var isMaintaining = false
    @State private var lastCleanupDate: Date?

    /// Shown as the limit until the container's settings are available (2 GiB).
    private static let placeholderLimitBytes = Int64(2 * 1_024 * 1_024 * 1_024)

    private var settings: CacheSettings? { container?.cacheSettings }

    /// Both maintenance buttons stay disabled while nothing is stored.
    private var storageIsEmpty: Bool { reclaimableByteCount == 0 && cachedTrackTotal == 0 }

    var body: some View {
        Section {
            usageRow

            if let settings {
                limitPicker(for: settings)
            }

            if let settings {
                formatPicker(for: settings)
            }

            if let settings {
                cleanupPreferenceRows(for: settings)
            }

            cleanUpNowButton
            clearStorageButton

        } header: {
            SettingsSectionHeader("Automatic music storage")
        } footer: {
            VStack(alignment: .leading, spacing: 5) {
                Text(String(localized: "Automatic storage reuses recently played music while Automatic Downloads is on. The oldest unprotected tracks are removed when this limit is reached. Saved music shares the same storage and is protected from automatic cleanup. Smart cleanup only removes old, re-downloadable streaming files and never removes offline downloads or the current playback buffer.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                ContextualGuideNote(
                    guide: .streamingCache,
                    message: String(localized: "The cache can be cleared at any time. Offline downloads and playlists are kept separately.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                )
            }
        }
        .task {
            await reloadStorageFigures()
            lastCleanupDate = await container?.cacheService.lastMaintenanceDate
        }
        .onChange(of: settings?.maxCacheMegabytes) { _, selectedMegabytes in
            guard let megabytes = selectedMegabytes else { return }
            Task {
                await container?.cacheService.setMaxBytes(Int64(megabytes) * 1_024 * 1_024)
                await reloadStorageFigures()
            }
        }
    }

    // MARK: - Rows

    private var usageRow: some View {
        LabeledContent {
            Text(usageSummary(limitBytes: settings?.maxCacheBytes ?? Self.placeholderLimitBytes))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        } label: {
            SettingsRowLabel(title: "Used", systemImage: "externaldrive.fill", color: .green)
        }
    }

    private func limitPicker(for settings: CacheSettings) -> some View {
        let model = Bindable(settings)
        return Picker(selection: model.maxCacheMegabytes) {
            ForEach(CacheSettings.storageOptionsMB, id: \.self) { megabytes in
                Text(capacityLabel(megabytes)).tag(megabytes)
            }
        } label: {
            HStack {
                SettingsRowLabel(title: "Storage Limit", systemImage: "tray.full.fill", color: Color.lumaAccent)
                Spacer()
                Text(capacityLabel(settings.maxCacheMegabytes))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .font(.body.weight(.medium))
            }
        }
        .pickerStyle(.menu)
    }

    private func formatPicker(for settings: CacheSettings) -> some View {
        let model = Bindable(settings)
        return Picker(selection: model.cacheFormat) {
            ForEach(CacheFormat.selectableCases) { format in
                Text(format.title).tag(format)
            }
        } label: {
            SettingsRowLabel(title: "Format", systemImage: "waveform", color: LumaColors.accent)
        }
        .pickerStyle(.menu)
    }

    @ViewBuilder
    private func cleanupPreferenceRows(for settings: CacheSettings) -> some View {
        let model = Bindable(settings)
        Toggle(isOn: model.cacheOverCellular) {
            SettingsRowLabel(title: "Use cellular data", systemImage: "antenna.radiowaves.left.and.right", color: .blue)
        }

        Toggle(isOn: model.autoCleanupEnabled) {
            SettingsRowLabel(title: "Clean up old streaming cache", systemImage: "clock.arrow.circlepath", color: .orange)
        }

        LabeledContent {
            Text(lastCleanupLabel)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        } label: {
            SettingsRowLabel(title: "Last cleanup", systemImage: "checkmark.circle", color: .green)
        }
    }

    private var cleanUpNowButton: some View {
        Button {
            Task { await cleanUpNow() }
        } label: {
            if isMaintaining {
                busyLabel("Cleaning…")
            } else {
                SettingsRowLabel(title: "Clean up now", systemImage: "sparkles", color: .orange)
            }
        }
        .disabled(isMaintaining || storageIsEmpty)
    }

    private var clearStorageButton: some View {
        Button(role: .destructive) {
            Task { await clearStoredTracks() }
        } label: {
            if clearInProgress {
                busyLabel("Clearing…")
            } else {
                SettingsRowLabel(title: "Clear automatic music storage", systemImage: "trash.fill", color: .red)
            }
        }
        .disabled(clearInProgress || storageIsEmpty)
    }

    /// A small spinner followed by the given progress text.
    private func busyLabel(_ title: LocalizedStringKey) -> some View {
        HStack(spacing: LumaSpacing.s) {
            ProgressView()
                .scaleEffect(0.8)
            Text(title)
        }
    }

    // MARK: - Formatting

    private func usageSummary(limitBytes: Int64) -> String {
        let used = ByteCountFormatter.string(fromByteCount: reclaimableByteCount, countStyle: .file)
        let limit = ByteCountFormatter.string(fromByteCount: limitBytes, countStyle: .file)
        return "\(used) / \(limit)"
    }

    private func capacityLabel(_ megabytes: Int) -> String {
        guard megabytes >= 1_024 else { return "\(megabytes) MB" }
        return "\(megabytes / 1_024) GB"
    }

    private var lastCleanupLabel: String {
        guard let date = lastCleanupDate else {
            return String(localized: "Never", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    // MARK: - Actions

    private func reloadStorageFigures() async {
        guard let service = container?.cacheService else { return }
        let reclaimable = await service.reclaimableBytes
        let tracks = await service.trackCount
        reclaimableByteCount = reclaimable
        cachedTrackTotal = tracks
    }

    private func cleanUpNow() async {
        guard let container else { return }
        isMaintaining = true
        defer { isMaintaining = false }
        let result = await container.cacheService.performMaintenance(
            policy: .manual,
            reason: .manual
        )
        lastCleanupDate = result.finishedAt
        let size = ByteCountFormatter.string(fromByteCount: result.freedBytes, countStyle: .file)
        await reloadStorageFigures()
        if result.removedCount > 0 {
            container.toastService.showConfirmation(
                String(localized: "Cleaned up \(size) of streaming cache.",
                       bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
            )
        }
    }

    private func clearStoredTracks() async {
        guard let service = container?.cacheService else { return }
        clearInProgress = true
        defer { clearInProgress = false }
        await service.clearAudioTracksOnly()
        await reloadStorageFigures()
    }
}
