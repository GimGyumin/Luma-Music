// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// What the listener opened from search before, newest first. Stands alone as a list, or sits
/// inside the search landing page's own scroll view (`embedsInScrollView`).
struct SearchHistoryListView: View {
    let serverId: String
    @Binding var path: NavigationPath
    var showsClearButton = true
    var embedsInScrollView = false
    var showsOfflineEmptyState = false
    var showsEmbeddedEmptyState = true
    /// An embedded history shows this many entries until "See All".
    var previewLimit: Int?

    @Environment(\.appContainer) private var container
    @State private var entries: [SearchHistoryRowData] = []
    @State private var revision = 0
    @State private var showsAll = false
    @State private var confirmsClearing = false

    private struct LoadTrigger: Equatable {
        let serverId: String
        let revision: Int
    }

    private var visibleEntries: [SearchHistoryRowData] {
        guard let previewLimit, !showsAll else { return entries }
        return Array(entries.prefix(previewLimit))
    }

    var body: some View {
        Group {
            if embedsInScrollView {
                embeddedHistory
            } else if entries.isEmpty {
                emptyPage
            } else {
                historyList
            }
        }
        .lumaDestructiveAlert(
            "Clear search history?",
            isPresented: $confirmsClearing,
            message: "This will remove all your recent searches. This action cannot be undone.",
            destructiveButtonTitle: String(localized: "Clear", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        ) {
            Task { await container?.searchHistoryService.clear(serverId: serverId) }
        }
        .task(id: LoadTrigger(serverId: serverId, revision: revision)) {
            guard let recent = await container?.searchHistoryService.recent(serverId: serverId),
                  !Task.isCancelled, recent != entries else { return }
            entries = recent
        }
        .onReceive(NotificationCenter.default.publisher(for: SearchHistoryService.didChange)) { note in
            if note.object as? String == serverId { revision &+= 1 }
        }
    }

    // MARK: - Layouts

    private var historyList: some View {
        List {
            Section {
                ForEach(entries) { entry in
                    historyRow(entry)
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
            } header: {
                historyHeader
            }
        }
        .listStyle(.plain)
    }

    @ViewBuilder
    private var embeddedHistory: some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: LumaSpacing.s) {
                historyHeader.padding(.horizontal, LumaSpacing.l)
                LazyVStack(spacing: 0) {
                    ForEach(visibleEntries) { historyRow($0) }
                }
            }
        } else if showsEmbeddedEmptyState {
            searchInvitation
                .frame(maxWidth: .infinity)
                .padding(.top, LumaSpacing.l)
        }
    }

    @ViewBuilder
    private var emptyPage: some View {
        if showsOfflineEmptyState {
            ContentUnavailableView(
                String(localized: "No Recent Searches", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                systemImage: "magnifyingglass",
                description: Text(String(localized: "Your recent searches will appear here.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            )
        } else {
            searchInvitation
        }
    }

    private var searchInvitation: some View {
        EmptyStateView(systemImage: "magnifyingglass", title: "Search your library",
                       subtitle: "Find songs, albums, artists, and playlists from your server.")
    }

    private var historyHeader: some View {
        HStack {
            Text(String(localized: "Recently Searched", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                .font(.lumaSectionTitle)
                .foregroundStyle(.primary)
            Spacer()
            Group {
                if let previewLimit, entries.count > previewLimit {
                    Button(showsAll
                           ? String(localized: "Show Less", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                           : String(localized: "See All", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)) {
                        showsAll.toggle()
                    }
                    .padding(.trailing, showsClearButton ? LumaSpacing.m : 0)
                }
                if showsClearButton {
                    Button("Clear") { confirmsClearing = true }
                }
            }
            .font(.lumaBody)
            .foregroundStyle(Color.lumaAccent)
        }
        .textCase(nil)
    }

    // MARK: - Rows

    private func historyRow(_ entry: SearchHistoryRowData) -> some View {
        Button { open(entry) } label: {
            SearchHistoryEntryRow(data: entry).equatable()
        }
        .buttonStyle(.plain)
        .modifier(SearchHistoryLongPressMenu(rowData: entry))
    }

    /// Opening an entry records it again, which moves it to the top.
    private func open(_ entry: SearchHistoryRowData) {
        Task {
            await container?.searchHistoryService.record(
                itemId: entry.itemId, itemType: entry.itemType, displayName: entry.displayName,
                coverArtId: entry.coverArtId, serverId: serverId
            )
        }
        path.append(SearchHistoryNavTarget(itemId: entry.itemId, itemType: entry.itemType,
                                           displayName: entry.displayName, coverArtId: entry.coverArtId))
    }
}

private struct SearchHistoryLongPressMenu: ViewModifier {
    let rowData: SearchHistoryRowData

    func body(content: Content) -> some View {
        switch rowData.itemType {
        case "album":
            content.albumLongPressMenu(
                id: rowData.itemId,
                name: rowData.displayName,
                coverArtId: rowData.coverArtId
            )
        case "playlist":
            content.playlistLongPressMenu(
                id: rowData.itemId,
                name: rowData.displayName,
                coverArtId: rowData.coverArtId
            )
        default:
            content
        }
    }
}
