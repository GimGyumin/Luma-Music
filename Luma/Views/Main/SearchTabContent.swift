// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import SwiftSonic

/// All changing search state stays below SearchView's navigation destination shell.
struct SearchTabContent: View {
    @Binding var path: NavigationPath
    var externalSearchQuery: Binding<String>?
    @Environment(\.appContainer) private var container
    @State private var localSearchQuery = ""
    @State private var viewModel: SearchViewModel?
    @State private var isSearchActive = false
    @FocusState private var searchFocused: Bool

    private var suggestionsVisible: Bool {
        searchFocused
    }
    @State private var category: SearchCategory = .all
    @State private var downloadsOnly = false

    private var searchQuery: Binding<String> { externalSearchQuery ?? $localSearchQuery }
    private var searchPlacement: SearchFieldPlacement {
        if #available(iOS 26.0, *) {
            .toolbarPrincipal
        } else {
            .navigationBarDrawer(displayMode: .always)
        }
    }
    private var trimmedQuery: String { searchQuery.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var serverId: String { container?.serverState.activeServer?.id.uuidString ?? "" }
    private var isOnline: Bool { container?.serverState.canUseServer != false }
    private var searchesDownloadsOnly: Bool { isOnline && downloadsOnly }
    private var searchRunKey: String {
        "\(trimmedQuery)|\(serverId)|\(container?.serverState.isServerReachable != false)|\(searchesDownloadsOnly)|\(isOnline)|\(viewModel != nil)"
    }

    private var searchContent: some View {
        VStack(spacing: 0) {
            if isSearchActive, path.isEmpty { searchScope }
            if !suggestionsVisible, !trimmedQuery.isEmpty { categoryPicker }

            Group {
                if trimmedQuery.isEmpty {
                    searchLanding
                } else if let vm = viewModel {
                    SearchResultsList(
                        viewModel: vm,
                        category: searchesDownloadsOnly ? .songs : category,
                        query: trimmedQuery,
                        showsSuggestions: suggestionsVisible,
                        downloadsOnly: searchesDownloadsOnly,
                        onSuggestion: { suggestion in
                            searchQuery.wrappedValue = suggestion
                            searchFocused = false
                        },
                        onRetry: {
                            await vm.retryLocalIndexIfNeeded()
                            await runSearch()
                        }
                    )
                } else {
                    LoadingStateView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Focus animates the small header/scope chrome. Inserting an entire history List
            // into that same transaction also animates every row while the keyboard lays out.
            .transaction { $0.animation = nil }
        }
    }

    private var searchableContent: some View {
        searchContent
        .navigationTitle(String(localized: "Search", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        // UISearchController already controls the toolbar during activation.
        // Reconfiguring its items when isSearchActive flips can replace the
        // first responder while the keyboard is still presenting.
        .lumaRootTabTitleAlignment()
        .searchable(text: searchQuery, isPresented: $isSearchActive,
            placement: searchPlacement,
            prompt: isOnline ? Text("Artists, Songs, Lyrics, and More") : Text(
                String(localized: "Library", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
            ))
        .searchFocused($searchFocused)
        .searchDictationBehavior(.inline(activation: .onSelect))
        .onSubmit(of: .search) { searchFocused = false }
        .onAppear {
            if viewModel == nil, let container {
                let store = SearchDownloadStore(modelContainer: container.modelContainer)
                viewModel = SearchViewModel(
                    libraryService: container.libraryService,
                    libraryIndex: container.libraryIndexService,
                    downloads: { [weak container] query in
                        guard let id = container?.serverState.activeServer?.id else { return [] }
                        return await store.matching(query, serverId: id)
                    },
                    personalSignals: { [weak container] in
                        guard let id = container?.serverState.activeServer?.id else { return [:] }
                        return await store.signals(serverId: id)
                    },
                    downloadedCollections: { [weak container] query in
                        guard let id = container?.serverState.activeServer?.id else {
                            return .init(artists: [], albums: [], playlists: [])
                        }
                        return await store.collections(query, serverId: id)
                    },
                    nativeSearch: { query, limit in
                        if #available(iOS 27.0, macOS 27.0, *) {
                            return await LumaNativeSearch.shared.search(query, limit: limit)
                        }
                        return nil
                    }
                )
            }
            viewModel?.prepareLocalIndex()
            if #available(iOS 27.0, macOS 27.0, *), let query = SiriSearchRequestStore.consume() {
                searchQuery.wrappedValue = query
            }
        }
    }

    var body: some View {
        Group {
            searchableContent
        }
        .onReceive(NotificationCenter.default.publisher(for: .lumaFocusSearch)) { _ in
            // The native search tab manages activation on modern iOS. This
            // notification is only a fallback for a deliberate legacy re-tap.
            if #available(iOS 26.0, *) { return }
            guard path.isEmpty, !searchFocused else { return }
            searchFocused = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .lumaSearchInApp)) { note in
            guard let query = note.userInfo?["query"] as? String else { return }
            searchQuery.wrappedValue = query
            _ = SiriSearchRequestStore.consume()
            searchFocused = false
        }
        .task(id: container?.libraryIndexService.lastIndexedAt) {
            await viewModel?.refreshLocalResults(includeDownloads: false)
        }
        .task(id: container?.libraryIndexService.lastError?.id) {
            guard container?.libraryIndexService.lastError != nil, !trimmedQuery.isEmpty else { return }
            await runSearch()
        }
        .onChange(of: path.count) { oldDepth, depth in
            if depth > oldDepth && searchFocused { searchFocused = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            if searchFocused { searchFocused = false }
        }
        .onDisappear {
            searchFocused = false
            isSearchActive = false
        }
        .onChange(of: searchesDownloadsOnly) { _, _ in category = .all }
        .onChange(of: isSearchActive) { _, active in
            if !active, trimmedQuery.isEmpty { category = .all }
        }
        .task(id: searchRunKey) { await runSearch() }
        .miniPlayerBottomMargin()
        .lumaContentWidth()
    }

    private func runSearch() async {
        await viewModel?.search(
            query: trimmedQuery,
            serverReachable: isOnline && container?.serverState.isServerReachable != false,
            downloadsOnly: searchesDownloadsOnly
        )
    }

    @ViewBuilder private var searchScope: some View {
        let library = String(localized: "Library", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        if isOnline {
            Picker(String(localized: "Search Scope", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), selection: $downloadsOnly) {
                Text(library).tag(false)
                Text(String(localized: "Downloads", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)).tag(true)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
        } else {
            Text(library)
                .font(.subheadline)
                .padding(.horizontal, 24)
                .frame(minWidth: 176, minHeight: 34)
                .lumaGlassCapsule()
                .accessibilityAddTraits(.isSelected)
                .padding(.bottom, 12)
        }
    }

    private var categoryPicker: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(searchesDownloadsOnly ? [.all, .songs] : SearchCategory.allCases) { item in
                    Button { category = item } label: { Text(item.title) }
                        .buttonStyle(.bordered)
                        .tint(category == item ? Color.accentColor : Color.secondary)
                        .accessibilityAddTraits(category == item ? .isSelected : [])
                }
            }
            .padding(.horizontal, 20)
        }
        .scrollIndicators(.hidden)
        .padding(.bottom, 10)
    }

    @ViewBuilder private var searchLanding: some View {
        if !isOnline {
            if isSearchActive {
                SearchHistoryListView(serverId: serverId, path: $path, showsOfflineEmptyState: true)
            } else {
                DeviceOfflineView()
            }
        } else {
            onlineSearchLanding
        }
    }

    @ViewBuilder private var onlineSearchLanding: some View {
        // In the field: the full recent-search list, as before. On the tab
        // without the field: a short recent list, then Search & Discover.
        ScrollView {
            if isSearchActive {
                SearchHistoryListView(serverId: serverId, path: $path, embedsInScrollView: true,
                                      showsEmbeddedEmptyState: true)
            } else {
                VStack(alignment: .leading, spacing: LumaSpacing.xl) {
                    SearchHistoryListView(serverId: serverId, path: $path, embedsInScrollView: true,
                                          showsEmbeddedEmptyState: false, previewLimit: 4)
                    SearchDiscoverView()
                }
                .padding(.top, LumaSpacing.s)
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }
}
