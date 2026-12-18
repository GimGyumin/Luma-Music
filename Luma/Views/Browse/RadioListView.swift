// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic
import OSLog

/// The server's internet radio stations; tapping a row starts that stream.
struct RadioListView: View {
    @Environment(\.appContainer) private var container
    @State private var stations: [InternetRadioStation] = []
    @State private var isFetching = false
    @State private var fetchError: Error?

    /// The first fetch is still running and there is nothing to show yet.
    private var isAwaitingFirstResults: Bool { isFetching && stations.isEmpty }

    var body: some View {
        Group { phaseContent }
            .lumaContentReveal(isReady: !isAwaitingFirstResults)
            .lumaContentWidth()
            .navigationTitle(String(localized: "Radio", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            .task(id: container?.serverState.isOnline) {
                // Fetch on appear and again whenever the connection comes back.
                guard container?.serverState.isOnline == true else { return }
                await fetchStations(bypassingCache: false)
            }
    }

    /// Loading, failure and empty states only apply while no stations are on screen.
    @ViewBuilder
    private var phaseContent: some View {
        if isAwaitingFirstResults {
            LoadingStateView()
        } else if stations.isEmpty, let fetchError {
            LoadFailureView(
                title: String(localized: "Unable to Load Radios", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                error: UserFacingError.from(fetchError),
                retry: { await fetchStations(bypassingCache: true) }
            )
        } else if stations.isEmpty {
            EmptyStateView(
                systemImage: "antenna.radiowaves.left.and.right",
                title: "No Radio Stations",
                subtitle: "No internet radio stations are configured on this server."
            )
        } else {
            stationList
        }
    }

    private var stationList: some View {
        List(stations, id: \.id) { station in
            Button {
                Task { await startPlayback(of: station) }
            } label: {
                RadioStationRow(station: station)
            }
            .buttonStyle(.plain)
        }
        .listStyle(.plain)
        .refreshable { await fetchStations(bypassingCache: true) }
        .miniPlayerBottomMargin()
        .transition(.opacity)
    }

    // MARK: - Actions

    /// Replaces the list on success. On failure the previous stations stay and the error is remembered,
    /// which only becomes visible when there is nothing else to show.
    private func fetchStations(bypassingCache: Bool) async {
        guard let service = container?.radioService else { return }
        isFetching = true
        defer { isFetching = false }
        do {
            let fetched = try await service.listStations(forceRefresh: bypassingCache)
            stations = fetched
            fetchError = nil
        } catch {
            fetchError = error
        }
    }

    private func startPlayback(of station: InternetRadioStation) async {
        guard let player = container?.playerService else { return }
        HapticFeedback.medium.trigger()
        do {
            try await player.playRadio(station)
        } catch let playbackError {
            container?.toastService.showError("Couldn’t play this radio station.")
            Logger.player.error("[RADIO] play failed: \(playbackError.logSummary, privacy: .public)")
        }
    }
}

// MARK: - Row

private struct RadioStationRow: View {
    let station: InternetRadioStation

    var body: some View {
        HStack(spacing: LumaSpacing.m) {
            artwork
            labels
            Spacer(minLength: 0)
            accentGlyph("play.circle.fill")
        }
        .padding(.vertical, LumaSpacing.xs)
        .contentShape(Rectangle())
    }

    /// The station's own cover when it has one, otherwise an antenna on a tinted tile of the same size.
    @ViewBuilder
    private var artwork: some View {
        if let coverId = Self.nonBlank(station.coverArt) {
            CoverArtCard(id: coverId, size: 56)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: LumaCornerRadius.standard, style: .continuous)
                    .fill(Color.lumaAccent.opacity(0.15))
                    .frame(width: 56, height: 56)
                accentGlyph("antenna.radiowaves.left.and.right")
            }
        }
    }

    private var labels: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(station.name)
                .font(.lumaCellTitle)
                .foregroundStyle(.primary)
                .lineLimit(1)
            if let homePage = Self.nonBlank(station.homePageUrl) {
                Text(homePage)
                    .font(.lumaCaption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
    }

    /// A large SF Symbol in the accent colour, used for the fallback tile and the play indicator.
    private func accentGlyph(_ symbolName: String) -> some View {
        Image(systemName: symbolName)
            .font(.title2)
            .foregroundStyle(Color.lumaAccent)
    }

    /// `nil` for a missing or empty string, otherwise the string itself.
    private static func nonBlank(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        return text
    }
}
