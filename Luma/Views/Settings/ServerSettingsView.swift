// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import OSLog
import SwiftSonic
import SwiftUI

struct ServerSettingsView: View {
    let server: ServerSnapshot

    @Environment(\.appContainer) private var container
    @State private var capabilities: ServerCapabilities?
    @State private var scanStatus: ScanStatus?
    @State private var isLoadingInfo = false
    @State private var isSyncing = false
    @State private var isScanning = false
    @State private var statusMessage: String?
    @State private var statusIsError = false
    @State private var pollTask: Task<Void, Never>?

    var body: some View {
        Form {
            connectionSection
            librarySection
            if let statusMessage {
                Section {
                    Text(statusMessage)
                        .font(.footnote)
                        .foregroundStyle(statusIsError ? .red : .secondary)
                }
            }
            serverInfoSection
        }
        .formStyle(.grouped)
        .modifier(SettingsSubpageStyle())
        .navigationTitle("Server")
        .task(id: server) {
            await loadInfo()
        }
        .onDisappear {
            pollTask?.cancel()
            pollTask = nil
            if scanStatus?.scanning == true { isScanning = false }
        }
    }

    private var connectionSection: some View {
        Section {
            if let service = container?.serverService {
                NavigationLink {
                    EditServerDestinationView(server: server, serverService: service)
                } label: {
                    SettingsRowLabel(title: "Server Configuration", systemImage: "server.rack", color: .blue)
                }
                .accessibilityIdentifier("luma.server.configuration")
            }
            SettingsValueRow("Display Name", value: server.displayName)
            SettingsValueRow("Address", value: server.baseURL)
        } header: {
            SettingsSectionHeader("Connection and sign-in")
        }
    }

    private var librarySection: some View {
        Section {
            SettingsActionRow("Sync Library Data", isBusy: isSyncing) {
                Task { await syncLibrary() }
            }
            .disabled(isScanning)

            Menu {
                Button("Quick Scan") { Task { await startScan(.quick) } }
                Button("Full Scan") { Task { await startScan(.full) } }
            } label: {
                SettingsRowLabel(title: "Scan Library", systemImage: "arrow.clockwise", color: .blue)
            }
            .menuIndicator(.visible)
            .disabled(isScanning || isSyncing)

            if let scanStatus {
                SettingsValueRow(
                    "Scan Status",
                    value: scanStatus.scanning
                        ? String(localized: "Scanning…", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                        : String(localized: "Idle", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                )
                if let count = scanStatus.count {
                    SettingsValueRow("Files indexed", value: count.formatted())
                }
                if let folders = scanStatus.folderCount {
                    SettingsValueRow("Folders", value: folders.formatted())
                }
                if let last = scanStatus.lastScan {
                    SettingsValueRow("Last scan", value: last.formatted(date: .abbreviated, time: .shortened))
                }
            }
        } header: {
            SettingsSectionHeader("Library")
        } footer: {
            SettingsSectionFooter("Sync refreshes favorites and clears Luma’s API caches. Quick Scan asks the server to rescan new or changed files; Full Scan forces a complete rescan when the server supports it (e.g. Navidrome).")
        }
    }

    @ViewBuilder
    private var serverInfoSection: some View {
        if isLoadingInfo || capabilities != nil || server.serverVersion != nil {
            Section {
                if let type = capabilities?.serverType {
                    SettingsValueRow("Server Type", value: type)
                }
                if let version = capabilities?.serverVersion ?? server.serverVersion {
                    SettingsValueRow("Server Version", value: version)
                }
                if let version = capabilities?.apiVersion {
                    SettingsValueRow("API Version", value: version)
                }
                if isLoadingInfo {
                    ProgressView().controlSize(.small)
                }
            } header: {
                SettingsSectionHeader("Server Info")
            }
        }
    }

    private func loadInfo() async {
        guard let container else { return }
        isLoadingInfo = true
        capabilities = nil
        scanStatus = nil
        defer { isLoadingInfo = false }
        do {
            let client = try await container.serverService.makeSwiftSonicClient()
            async let serverCapabilities = try? client.refreshCapabilities()
            async let latestScan = try? client.getScanStatus()
            let (loadedCapabilities, loadedScan) = await (serverCapabilities, latestScan)
            guard !Task.isCancelled, container.serverState.activeServer == server else { return }
            capabilities = loadedCapabilities
            if !isSyncing && !isScanning {
                scanStatus = loadedScan
                if loadedScan?.scanning == true {
                    isScanning = true
                    beginPolling()
                }
            }
        } catch {
            guard !Task.isCancelled else { return }
            Logger.settings.error("Server info load failed: \(error.logSummary, privacy: .public)")
        }
    }

    private func syncLibrary() async {
        guard let container else { return }
        isSyncing = true
        defer { isSyncing = false }
        do {
            await container.libraryService.invalidateClientCache()
            await container.playlistService.invalidateClientCache()
            await container.radioService.invalidateClientCache()
            try await container.favoritesService.syncFromServer()
            present(String(localized: "Library data synced.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), error: false)
        } catch {
            Logger.settings.error("Library sync failed: \(error.logSummary, privacy: .public)")
            present(error.localizedDescription, error: true)
        }
    }

    private func startScan(_ mode: LibraryScanMode) async {
        guard let container, container.serverState.activeServer?.id == server.id else { return }
        isScanning = true
        present(
            mode == .full
                ? String(localized: "Starting full scan…", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                : String(localized: "Starting quick scan…", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
            error: false
        )
        do {
            let status = try await LibraryScanService.startScan(
                mode: mode,
                baseURL: server.baseURL,
                username: server.username,
                serverService: container.serverService
            )
            scanStatus = status
            if status.scanning {
                present(String(localized: "Scan started on the server.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), error: false)
                beginPolling()
            } else {
                isScanning = false
                present(String(localized: "Scan finished.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), error: false)
                prepareLibraryAfterScan()
            }
        } catch {
            isScanning = false
            Logger.settings.error("Scan failed: \(error.logSummary, privacy: .public)")
            present(error.localizedDescription, error: true)
        }
    }

    private func beginPolling() {
        pollTask?.cancel()
        pollTask = Task {
            guard let container else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { break }
                do {
                    let status = try await LibraryScanService.status(
                        serverService: container.serverService
                    )
                    scanStatus = status
                    if !status.scanning {
                        isScanning = false
                        present(String(localized: "Scan finished.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), error: false)
                        prepareLibraryAfterScan()
                        break
                    }
                } catch {
                    isScanning = false
                    present(error.localizedDescription, error: true)
                    break
                }
            }
        }
    }

    /// A scan is how the user says "I just added music", so the local index and the artwork are
    /// prepared immediately instead of waiting for the next launch to notice the new file count.
    ///
    /// This is also the in-app trigger for the library-preparation Live Activity: it runs while the
    /// user is watching Settings, which is exactly the "task the user is actively tracking" case
    /// ActivityKit asks for. The pass itself still decides whether there is anything to do.
    private func prepareLibraryAfterScan() {
        guard let container else { return }
        Task {
            await container.libraryPreparationService.prepareIfLibraryChanged(
                serverService: container.serverService,
                libraryService: container.libraryService,
                indexService: container.libraryIndexService,
                coverPreload: container.albumCoverPreloadService
            )
        }
    }

    private func present(_ message: String, error: Bool) {
        statusMessage = message
        statusIsError = error
    }
}
