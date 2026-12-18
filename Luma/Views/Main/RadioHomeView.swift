// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import SwiftUI
import SwiftSonic

/// The Radio tab: stations built from the library's artists, Smart Shuffle, and
/// the server's internet radio stations.
struct RadioHomeView: View {
    @Environment(\.appContainer) private var container
    @State private var stations: [InternetRadioStation] = []
    @State private var isStartingShuffle = false

    private var isOnline: Bool { container?.serverState.canUseServer != false }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 32) {
                SmartShuffleBanner(albums: container?.homeDiscoveryFeed.recentlyAdded ?? [],
                                   isLoading: isStartingShuffle) {
                    Task { await startSmartShuffle() }
                }
                if let feed = container?.homeDiscoveryFeed {
                    let artists = feed.stationArtists(from: feed.recentlyAdded)
                    if !artists.isEmpty { RecommendedStationsShelf(artists: artists) }
                }
                internetRadioSection
            }
            .padding(LumaSpacing.l)
        }
        .miniPlayerBottomMargin()
        .lumaContentWidth(.fill)
        .navigationTitle(String(localized: "Radio", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        .lumaRootTabTitleAlignment()
        .lumaServerReachability()
        .task(id: "\(container?.serverState.activeServer?.id.uuidString ?? ""):\(isOnline)") {
            guard let container, isOnline else { return }
            // Radio is not the first tab: let Home's first list return.
            await AppBootGate.waitForHome()
            guard !Task.isCancelled else { return }
            await container.homeDiscoveryFeed.load()
            // A server without internet radio simply has no section.
            stations = (try? await container.radioService.listStations(forceRefresh: false)) ?? []
        }
        .refreshable {
            await container?.homeDiscoveryFeed.load(forceRefresh: true)
            stations = (try? await container?.radioService.listStations(forceRefresh: true)) ?? []
        }
    }

    private var internetRadioSection: some View {
        VStack(alignment: .leading, spacing: LumaSpacing.s) {
            NavigationLink {
                RadioListView()
            } label: {
                HomeShelfHeading(title: String(localized: "Internet Radio", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), showsChevron: true)
            }
            .buttonStyle(.plain)
            if stations.isEmpty {
                Text(String(localized: "Stations added on your server appear here.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: LumaSpacing.s) {
                        ForEach(stations, id: \.id) { RadioCard(station: $0) }
                    }
                }
            }
        }
    }

    private func startSmartShuffle() async {
        guard let container, !isStartingShuffle else { return }
        isStartingShuffle = true
        defer { isStartingShuffle = false }
        do {
            try await container.playerService.playSmartShuffle()
        } catch LumaError.smartShuffleEmpty {
            container.toastService.showError(String(localized: "Smart Shuffle needs more music. Play or download more songs first.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        } catch {
            container.toastService.showError(String(localized: "Couldn’t start Smart Shuffle. Try again.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        }
    }
}
