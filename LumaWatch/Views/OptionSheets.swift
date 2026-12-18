// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import WatchKit

/// A row in the sheets of actions.
struct OptionCard: View {
    let title: LocalizedStringKey
    var subtitle: String?
    let icon: MenuIcon

    var body: some View {
        HStack(spacing: WatchMetrics.rowSpacing) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.title3)
                if let subtitle {
                    Text(subtitle)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            MenuIconView(icon: icon)
                .font(.title3)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: WatchMetrics.cardHeight)
        .accessibilityElement(children: .combine)
    }
}

/// Adds a song or an album to the playlist that is chosen.
struct PlaylistPicker: View {
    let subject: WatchSubject
    @Environment(WatchStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var list = PagedList<WatchItem>()
    @State private var addingID: String?
    @State private var addedID: String?
    @State private var problem: WatchProblem?

    var body: some View {
        List {
            ForEach(list.elements) { playlist in
                Button {
                    add(to: playlist)
                } label: {
                    HStack {
                        WatchRow(title: playlist.title, subtitle: nil, artworkID: playlist.artworkID)
                        Spacer(minLength: 0)
                        if addingID == playlist.id {
                            ProgressView()
                                .frame(width: WatchMetrics.menuIconWidth)
                        } else if addedID == playlist.id {
                            Image(systemName: "checkmark")
                                .accessibilityLabel(Text("Added"))
                        }
                    }
                }
                .disabled(addingID != nil || addedID != nil)
                .onAppear { list.loadMoreIfLast(playlist, fetch: page) }
            }
            ListStatusRow(list: list, emptyTitle: "No Playlists") {
                await list.reload(fetch: page)
            }
        }
        .task {
            if list.elements.isEmpty { await list.reload(fetch: page) }
        }
        .problemAlert($problem)
    }

    private func add(to playlist: WatchItem) {
        addingID = playlist.id
        Task {
            defer { addingID = nil }
            do {
                try await store.addToPlaylist(id: playlist.id, subject)
                addedID = playlist.id
                WKInterfaceDevice.current().play(.success)
                // Long enough to see the checkmark.
                try? await Task.sleep(for: .seconds(1))
                dismiss()
            } catch {
                problem = WatchProblem(error)
            }
        }
    }

    private func page(_ offset: Int) async throws -> WatchPage<WatchItem> {
        try await store.items(in: .playlists, offset: offset)
    }
}

/// Asks the server for a link, then offers the system's share sheet for it.
struct ShareScreen: View {
    let subject: WatchSubject
    let title: String
    @Environment(WatchStore.self) private var store
    @State private var link: URL?
    @State private var problem: WatchProblem?

    var body: some View {
        ScrollView {
            if let link {
                Text(title)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                ShareLink(item: link, subject: Text(title)) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            } else if let problem {
                EmptyMessage(title: problem.title, explanation: problem.explanation)
                Button("Try Again") {
                    Task { await load() }
                }
            } else {
                ProgressView()
            }
        }
        .task { await load() }
    }

    private func load() async {
        guard link == nil else { return }
        problem = nil
        do {
            link = try await store.shareLink(subject)
        } catch {
            guard !Task.isCancelled else { return }
            problem = WatchProblem(error)
        }
    }
}

/// What a sheet of actions is about.
struct OptionsHeader: View {
    let title: String
    let subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
            if let subtitle {
                Text(subtitle)
                    .foregroundStyle(.secondary)
            }
        }
        .lineLimit(2)
        .listRowBackground(Color.clear)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Stars an album or an artist and stays open to show it, or says why it could not.
struct FavoriteCard: View {
    let subject: WatchSubject
    let isFavorite: Bool
    let changed: (Bool) -> Void
    @Environment(WatchStore.self) private var store
    @State private var isSending = false
    @State private var problem: WatchProblem?

    var body: some View {
        Button {
            isSending = true
            Task {
                defer { isSending = false }
                do {
                    try await store.star(subject, !isFavorite)
                    changed(!isFavorite)
                } catch {
                    problem = WatchProblem(error)
                }
            }
        } label: {
            OptionCard(title: isFavorite ? "Remove from Favorites" : "Add to Favorites",
                       icon: .symbol(isFavorite ? "star.fill" : "star"))
        }
        .disabled(isSending)
        .problemAlert($problem)
    }
}
