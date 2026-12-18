// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// What the watch has saved. Everything here plays without the iPhone or a network.
struct DownloadsScreen: View {
    @Environment(WatchStore.self) private var store

    var body: some View {
        @Bindable var downloads = store.downloads
        List {
            if downloads.index.visible.isEmpty {
                EmptyMessage(title: "No Downloads", explanation: "Downloaded music plays without your iPhone.")
                    .listRowBackground(Color.clear)
            }
            ForEach(downloads.index.visible, id: \.collection) { saved in
                NavigationLink(value: WatchRoute.saved(saved.collection)) {
                    WatchRow(title: saved.title, subtitle: progress(saved), artworkID: saved.artworkID)
                }
                .swipeActions {
                    Button("Remove Download", systemImage: "trash", role: .destructive) {
                        downloads.remove(saved.collection)
                    }
                }
            }
            if downloads.isStorageFull {
                Text("Not enough storage on Apple Watch.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
            }
            Toggle("Add Recently Played", isOn: $downloads.savesRecentMusic)
            if downloads.usedBytes > 0 {
                LabeledContent("Used", value: Int64(downloads.usedBytes).formatted(.byteCount(style: .file)))
            }
        }
        .musicTitle(Text("Downloaded"))
        .nowPlayingButton()
    }

    /// Nil once every song has arrived.
    private func progress(_ saved: WatchSavedCollection) -> String? {
        guard !store.downloads.isComplete(saved.collection) else { return nil }
        guard !saved.songs.isEmpty else { return String(localized: "Waiting to Download") }
        return String(localized: "\(store.downloads.savedCount(of: saved)) of \(saved.songs.count) songs")
    }
}

/// The songs of one saved collection.
struct SavedCollectionScreen: View {
    let collection: WatchCollection
    @Environment(WatchStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let downloads = store.downloads
        let saved = downloads.index[collection]
        List {
            if let saved, downloads.savedCount(of: saved) > 0 {
                PlayButtons {
                    store.playSaved(collection)
                } shuffle: {
                    store.playSaved(collection, shuffled: true)
                }
            }
            ForEach(saved?.songs ?? [], id: \.track.index) { song in
                Button {
                    store.playSaved(collection, fromRow: song.track.index)
                } label: {
                    TrackRow(track: song.track, isCurrent: song.track.trackID == store.nowPlaying?.trackID)
                }
                .disabled(!downloads.arrived.contains(song.fileName))
            }
            if saved != nil, !downloads.isComplete(collection), !downloads.isDownloading(collection) {
                Button("Try Again", systemImage: "arrow.clockwise") {
                    Task { await downloads.resume() }
                }
            }
            if saved != nil {
                Button("Remove Download", systemImage: "trash", role: .destructive) {
                    dismiss()
                    downloads.remove(collection)
                }
            }
        }
        .musicTitle(Text(saved?.title ?? ""))
        .nowPlayingButton()
    }
}

/// Play and Shuffle side by side above a song list, and whatever else belongs beside them.
struct PlayButtons<Extra: View>: View {
    let play: () -> Void
    let shuffle: () -> Void
    @ViewBuilder var extra: Extra

    var body: some View {
        HStack {
            Button("Play", systemImage: "play.fill", action: play)
            Button("Shuffle", systemImage: "shuffle", action: shuffle)
            extra
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.bordered)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
    }
}

extension PlayButtons where Extra == EmptyView {
    init(play: @escaping () -> Void, shuffle: @escaping () -> Void) {
        self.init(play: play, shuffle: shuffle) { EmptyView() }
    }
}
