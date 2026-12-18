// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic

/// Music-style "Add to Playlist": search, sort, a Recent section and all
/// playlists, with New Playlist and multi-select at the bottom.
struct AddToPlaylistSheet: View {
    let songs: [DisplayableSong]

    @Environment(\.appContainer) private var container
    @Environment(\.dismiss) private var dismiss
    /// Created on first appearance, once the container's services are reachable.
    @State private var model: AddToPlaylistViewModel?
    @State private var isCreatingPlaylist = false
    @State private var duplicatePrompt: DuplicatePrompt?
    @State private var query = ""
    @State private var isSelecting = false
    @State private var selectedIDs: Set<String> = []
    @State private var isAddingSelection = false
    @AppStorage("luma.addToPlaylist.sort") private var sortOrder: AddToPlaylistSort = .type

    init(song: DisplayableSong) {
        self.songs = [song]
    }

    init(songs: [DisplayableSong]) {
        self.songs = songs
    }

    private var selectionName: String {
        if let song = songs.first, songs.count == 1 { return song.title }
        return LumaCountLabel.songs(songs.count)
    }

    var body: some View {
        Group {
            NavigationStack {
                Group {
                    if let model {
                        playlistPicker(model)
                    } else {
                        ProgressView()
                    }
                }
                .navigationTitle(Text("Add to Playlist"))
                .navigationBarTitleDisplayModeInline()
                .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                            prompt: Text("Find in Playlists"))
                .toolbar { sheetToolbar }
            }
        }
        .onAppear { prepareModel() }
        .sheet(isPresented: $isCreatingPlaylist) { createPlaylistSheet }
        .alert("Already in Playlist", isPresented: isShowingDuplicatePrompt, presenting: duplicatePrompt) { prompt in
            Button("Cancel", role: .cancel) { duplicatePrompt = nil }
            Button("Add Anyway", role: .lumaConfirm) { addAnyway(to: prompt.target) }
        } message: { prompt in
            Text("\"\(prompt.selectionTitle)\" is already in \"\(prompt.targetName)\". Add it again?")
        }
    }

    // MARK: - Setup and alert plumbing

    private func prepareModel() {
        guard model == nil, let container else { return }
        let created = AddToPlaylistViewModel(
            songs: songs,
            playlistService: container.playlistService,
            toastService: container.toastService,
            serverID: container.serverState.activeServer?.id
        )
        model = created
        Task { await created.load() }
    }

    private var createPlaylistSheet: some View {
        CreatePlaylistSheet(seedCoverArtIds: songs.map(\.effectiveCoverArtId)) { newPlaylist in
            Task {
                guard await model?.handleNewPlaylistCreated(newPlaylist) == true else { return }
                dismiss()
            }
        }
    }

    private var isShowingDuplicatePrompt: Binding<Bool> {
        Binding(
            get: { duplicatePrompt != nil },
            set: { shown in
                if !shown { duplicatePrompt = nil }
            }
        )
    }

    /// "Add Anyway": the user accepted the duplicate, so skip the membership check.
    private func addAnyway(to target: Playlist) {
        guard let model else { return }
        duplicatePrompt = nil
        Task {
            guard await model.forceAdd(to: target) else { return }
            dismiss()
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var sheetToolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            if isSelecting {
                LumaToolbarCancelButton {
                    isSelecting = false
                    selectedIDs = []
                }
            } else {
                LumaToolbarCloseButton { dismiss() }
            }
        }
        ToolbarItem(placement: .confirmationAction) {
            if isSelecting {
                if isAddingSelection {
                    ProgressView().controlSize(.small)
                } else {
                    LumaToolbarConfirmButton(title: "Add", isEnabled: !selectedIDs.isEmpty) {
                        Task { await addSelection() }
                    }
                }
            }
        }
        ToolbarItem(placement: .primaryAction) {
            if !isSelecting { sortPicker }
        }
        if #available(iOS 26, *) {
            ToolbarItem(placement: .bottomBar) { newPlaylistButton }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) { selectButton }
        } else {
            ToolbarItemGroup(placement: .bottomBar) {
                newPlaylistButton
                Spacer()
                selectButton
            }
        }
    }

    private var sortPicker: some View {
        Menu {
            Picker("Sort By", selection: $sortOrder) {
                ForEach(AddToPlaylistSort.allCases, id: \.self) { order in
                    Text(order.label).tag(order)
                }
            }
        } label: {
            Label("Sort By", systemImage: "arrow.up.arrow.down")
        }
        .accessibilityLabel(Text("Sort By"))
    }

    private var newPlaylistButton: some View {
        Button {
            isCreatingPlaylist = true
        } label: {
            Label("New Playlist", systemImage: "plus")
        }
        .disabled(isSelecting || container?.serverState.isOnline != true)
    }

    private var selectButton: some View {
        Button {
            isSelecting.toggle()
            selectedIDs = []
        } label: {
            Label("Select Playlists", systemImage: "checklist")
        }
        .disabled(model?.playlists.isEmpty != false)
    }

    // MARK: - List

    /// Applies the search text (trimmed, case-insensitive) and then the chosen sort order.
    private func visible(_ playlists: [Playlist]) -> [Playlist] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return sortOrder.sorted(playlists) }
        return sortOrder.sorted(playlists.filter { $0.name.localizedCaseInsensitiveContains(needle) })
    }

    @ViewBuilder
    private func playlistPicker(_ model: AddToPlaylistViewModel) -> some View {
        let hasNoPlaylists = model.playlists.isEmpty
        if hasNoPlaylists && model.isLoading {
            ProgressView()
        } else if hasNoPlaylists {
            ContentUnavailableView("No Playlists", systemImage: "music.note.list",
                                   description: Text("No playlists yet. Tap + to create one."))
        } else {
            let all = visible(model.playlists)
            let recent = query.isEmpty ? model.recentPlaylists : []
            List {
                if recent.count > 0 {
                    playlistSection(Text("Recent"), recent, model: model)
                }
                playlistSection(Text("All Playlists"), all, model: model)
            }
            .listStyle(.plain)
            .overlay {
                if all.isEmpty, !query.isEmpty { ContentUnavailableView.search(text: query) }
            }
        }
    }

    private func playlistSection(_ title: Text, _ playlists: [Playlist], model: AddToPlaylistViewModel) -> some View {
        Section {
            ForEach(playlists) { playlist in row(playlist, model: model) }
        } header: {
            title.font(.title3.weight(.bold)).foregroundStyle(.primary).textCase(nil)
        }
    }

    private func row(_ playlist: Playlist, model: AddToPlaylistViewModel) -> some View {
        Button {
            guard !isSelecting else {
                toggleSelection(of: playlist.id)
                return
            }
            HapticFeedback.light.trigger()
            Task {
                switch await model.checkAndAdd(to: playlist) {
                case .added: dismiss()
                case .duplicate: duplicatePrompt = DuplicatePrompt(target: playlist, selectionTitle: selectionName)
                case .failed: break
                }
            }
        } label: {
            PlaylistPickRow(entry: playlist, model: model,
                            selection: isSelecting ? selectedIDs.contains(playlist.id) : nil)
        }
        .buttonStyle(.plain)
        .disabled(model.addingToPlaylistIds.contains(playlist.id) || isAddingSelection)
    }

    private func toggleSelection(of playlistID: String) {
        if selectedIDs.remove(playlistID) == nil {
            selectedIDs.insert(playlistID)
        }
    }

    private func addSelection() async {
        guard let model else { return }
        isAddingSelection = true
        let chosen = model.playlists.filter { selectedIDs.contains($0.id) }
        let added = await model.addToMany(chosen)
        isAddingSelection = false
        if added { dismiss() }
    }
}

/// Sort orders offered by Add to Playlist. `type` keeps the server's order.
enum AddToPlaylistSort: String, CaseIterable {
    case title, dateAdded, dateUpdated, type

    var label: LocalizedStringKey {
        switch self {
        case .title: "Title"
        case .dateAdded: "Date Added"
        case .dateUpdated: "Date Updated"
        case .type: "Playlist Type"
        }
    }

    func sorted(_ playlists: [Playlist]) -> [Playlist] {
        switch self {
        case .title:
            playlists.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .dateAdded:
            playlists.sorted { ($0.created ?? .distantPast) > ($1.created ?? .distantPast) }
        case .dateUpdated:
            playlists.sorted { ($0.changed ?? .distantPast) > ($1.changed ?? .distantPast) }
        case .type:
            playlists
        }
    }
}

// MARK: - Duplicate alert data

/// What the "Already in Playlist" alert needs: the playlist the user tapped and how to name the selection.
private struct DuplicatePrompt {
    let target: Playlist
    let selectionTitle: String
    var targetName: String { target.name }
}

// MARK: - Row

private struct PlaylistPickRow: View {
    let entry: Playlist
    let model: AddToPlaylistViewModel
    /// `nil` outside multi-select; otherwise whether this playlist is selected.
    let selection: Bool?

    private var addInFlight: Bool { model.addingToPlaylistIds.contains(entry.id) }

    var body: some View {
        HStack(spacing: LumaSpacing.m) {
            if let selection {
                Image(systemName: selection ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selection ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
            }
            PlaylistCoverThumbnail(playlistId: entry.id, serverId: nil, coverArtId: entry.coverArt ?? entry.id,
                                   title: entry.name, size: 48, cornerRadius: LumaCornerRadius.s)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if model.alreadyContains[entry.id] == true {
                    Text(model.songCount == 1 ? "Song already in playlist" : "Songs already in playlist")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if addInFlight {
                ProgressView().scaleEffect(0.8).frame(width: 22, height: 22)
            }
        }
        .padding(.vertical, LumaSpacing.xs)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selection == true ? [.isButton, .isSelected] : .isButton)
        .task(id: entry.id) { await model.checkMembership(of: entry) }
    }
}
