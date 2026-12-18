// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic

struct DiscoverView: View {
    @Environment(\.appContainer) private var container
    @State private var model: DiscoverViewModel?
    @State private var modelServerID: String?
    /// The shelves below the first load once per account, then only on pull to refresh.
    @State private var didLoadSecondary = false

    private var isOnline: Bool { container?.serverState.canUseServer != false }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 32) {
                if let recent = container?.homeDiscoveryFeed.recentlyAdded, !recent.isEmpty {
                    AdaptiveAlbumShelf(title: String(localized: "Recently Added", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                                       albums: recent, prominent: true, showsSeeAll: true)
                }
                MoodPlaylistShelf()
                if let model {
                    spatialAudioSection(model)
                    replaySection(model)
                }
            }
            .padding(16)
        }
        .miniPlayerBottomMargin()
        .lumaContentWidth(.fill)
        .navigationTitle(String(localized: "New Music", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        .lumaRootTabTitleAlignment()
        .lumaServerReachability()
        .task(id: "\(container?.serverState.activeServer?.localReplayID ?? ""):\(isOnline)") { await loadPage() }
        .refreshable { await refreshPage() }
    }

    // MARK: - Loading

    private func loadPage() async {
        guard let container, isOnline else {
            didLoadSecondary = false
            return
        }
        prepareModel(in: container)
        // Home opens first; its first shelf goes before anything here.
        await AppBootGate.waitForHome()
        guard !Task.isCancelled else { return }
        await container.homeDiscoveryFeed.load()
        guard !didLoadSecondary else { return }
        await model?.loadSpatialAlbums()
        await model?.loadReplaySummary(from: container.statsService, serverState: container.serverState)
        if !Task.isCancelled { didLoadSecondary = true }
    }

    private func refreshPage() async {
        guard let container else { return }
        await container.homeDiscoveryFeed.load(forceRefresh: true)
        await model?.loadSpatialAlbums(force: true)
        await model?.loadReplaySummary(from: container.statsService, serverState: container.serverState)
        didLoadSecondary = true
    }

    private func prepareModel(in container: AppContainer) {
        let serverID = container.serverState.activeServer?.id.uuidString
        guard model == nil || modelServerID != serverID else { return }
        model = DiscoverViewModel(
            libraryService: container.libraryService,
            recommendationService: container.recommendationService,
            serverId: serverID
        )
        modelServerID = serverID
        didLoadSecondary = false
    }

    // MARK: - Sections

    @ViewBuilder
    private func spatialAudioSection(_ model: DiscoverViewModel) -> some View {
        let title = String(localized: "Spatial Audio", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        if !model.spatialAlbums.isEmpty {
            AdaptiveAlbumShelf(title: title, albums: model.spatialAlbums, showArtist: true)
        } else if model.isLoadingSpatialAlbums {
            VStack(alignment: .leading, spacing: LumaSpacing.s) {
                Text(title).font(.lumaSectionTitle)
                albumPlaceholders
            }
        }
    }

    private func replaySection(_ model: DiscoverViewModel) -> some View {
        VStack(alignment: .leading, spacing: LumaSpacing.s) {
            HStack {
                Text(String(localized: "Replay", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                    .font(.lumaSectionTitle)
                Spacer(minLength: 0)
                NavigationLink(value: HomeDestination.replay) {
                    Image(systemName: "chevron.right")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "View Listening Stats", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            }
            NavigationLink(value: HomeDestination.replay) {
                ReplaySummaryCard(data: model.replaySummary, isLoading: model.isLoadingReplaySummary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Open Replay", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        }
    }

    private var albumPlaceholders: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: LumaSpacing.s) {
                ForEach(0..<6, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: LumaSpacing.xs) {
                        SkeletonBlock(width: 140, height: 140, cornerRadius: LumaCornerRadius.standard)
                        SkeletonBlock(width: 110, height: 12)
                        SkeletonBlock(width: 80, height: 10)
                    }
                    .frame(width: 140)
                }
            }
        }
        .allowsHitTesting(false)
    }
}
