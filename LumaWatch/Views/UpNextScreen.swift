// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// The queue from the playing song on, with the shuffle and repeat controls. While the watch
/// plays, it is the watch's own queue.
struct UpNextScreen: View {
    @Environment(WatchStore.self) private var store
    @State private var list = PagedList<WatchTrack>()

    /// Anything that reorders or advances the queue.
    private var queueKey: String {
        guard let playing = store.nowPlaying else { return "" }
        return "\(playing.trackID)|\(playing.queueRevision)|\(store.staleListRevision)"
    }

    var body: some View {
        List {
            if let playing = store.nowPlaying {
                if !store.isPlayingOnWatch {
                    Button {
                        store.perform(.toggleShuffle)
                    } label: {
                        LabeledContent {
                            Text(playing.isShuffled ? "On" : "Off")
                        } label: {
                            Label("Shuffle", systemImage: "shuffle")
                        }
                    }
                }
                Button {
                    store.perform(.cycleRepeat)
                } label: {
                    LabeledContent {
                        Text(repeatTitle(playing.repeatMode))
                    } label: {
                        Label("Repeat", systemImage: playing.repeatMode == .one ? "repeat.1" : "repeat")
                    }
                }
            }

            if let held = store.watchPlayer.queue {
                ForEach(held.upcoming, id: \.track.index) { stream in
                    Button {
                        store.playQueueItem(stream.track)
                    } label: {
                        TrackRow(track: stream.track, isCurrent: stream == held.currentStream)
                    }
                }
            } else {
                ForEach(list.elements) { track in
                    Button {
                        store.playQueueItem(track)
                    } label: {
                        TrackRow(track: track, isCurrent: track == list.elements.first)
                    }
                    .onAppear { list.loadMoreIfLast(track, fetch: page) }
                }

                ListStatusRow(list: list, emptyTitle: "No Songs") {
                    await list.reload(fetch: page)
                }
            }
        }
        .musicTitle(Text("Up Next"))
        .task(id: queueKey) {
            guard !store.isPlayingOnWatch else { return }
            // The iPhone rebuilds the queue just after it reports the change.
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await list.reload(fetch: page)
        }
    }

    private func repeatTitle(_ mode: RepeatMode) -> LocalizedStringKey {
        switch mode {
        case .off: "Off"
        case .all: "All"
        case .one: "One Song"
        }
    }

    private func page(_ offset: Int) async throws -> WatchPage<WatchTrack> {
        try await store.tracks(.queue(offset: offset))
    }
}
