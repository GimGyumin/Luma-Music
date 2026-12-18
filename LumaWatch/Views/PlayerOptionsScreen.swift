// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// The sheet behind Now Playing's AirPlay button, in the order Now Playing on Apple Watch uses,
/// with what only Luma has at the end.
struct PlayerOptionsScreen: View {
    private enum Page: String, Identifiable {
        case outputs, playlists, share, suggestions
        var id: Self { self }
    }

    @Environment(WatchStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var page: Page?

    var body: some View {
        List {
            if let playing = store.nowPlaying {
                Button {
                    page = .outputs
                } label: {
                    OptionCard(
                        title: "AirPlay", subtitle: store.isPlayingOnWatch ? "Apple Watch" : "iPhone",
                        icon: .symbol(playing.output?.kind.systemImage ?? "airplayaudio"))
                }
                if !playing.isLiveStream { songActions(playing) }
            } else {
                // The system's Now Playing cannot wake a closed iPhone app into its last session.
                Button {
                    dismiss()
                    store.perform(.play)
                } label: {
                    OptionCard(title: "Play", icon: .symbol("play.fill"))
                }
            }
            Button {
                page = .suggestions
            } label: {
                OptionCard(title: "Suggestions", icon: .noteStack)
            }
        }
        .sheet(item: $page) { page in
            Group {
                switch page {
                case .outputs:
                    OutputsScreen { dismiss() }
                case .playlists:
                    if let playing = store.nowPlaying { PlaylistPicker(subject: .song(id: playing.trackID)) }
                case .share:
                    if let playing = store.nowPlaying { ShareScreen(subject: .song(id: playing.trackID), title: playing.title) }
                case .suggestions:
                    SuggestionsScreen { album in
                        self.page = nil
                        dismiss()
                        store.play(.album(id: album.id))
                    }
                }
            }
            .environment(store)
        }
    }

    @ViewBuilder
    private func songActions(_ playing: WatchNowPlaying) -> some View {
        Button {
            leave(to: .upNext)
        } label: {
            OptionCard(title: "Up Next", icon: .symbol("list.bullet"))
        }
        Button {
            page = .playlists
        } label: {
            OptionCard(title: "Add to Playlist…", icon: .symbol("text.badge.plus"))
        }
        Button {
            page = .share
        } label: {
            OptionCard(title: "Share Song…", icon: .symbol("square.and.arrow.up"))
        }
        // These change what the iPhone is playing, not what the watch holds.
        if !store.isPlayingOnWatch {
            Button {
                dismiss()
                store.toggleFavorite()
            } label: {
                OptionCard(
                    title: playing.isFavorite ? "Remove from Favorites" : "Add to Favorites",
                    icon: .symbol(playing.isFavorite ? "star.fill" : "star")
                )
            }
        }
        if let artistID = playing.artistID {
            Button {
                leave(to: .artist(id: artistID))
            } label: {
                OptionCard(title: "Go to Artist", icon: .symbol("music.mic"))
            }
        }
        if let albumID = playing.albumID {
            Button {
                leave(to: .album(id: albumID))
            } label: {
                OptionCard(title: "Go to Album", icon: .symbol("square.stack"))
            }
        }
        if !store.isPlayingOnWatch {
            Button {
                dismiss()
                store.perform(.playSimilar)
            } label: {
                OptionCard(title: "Play Similar", icon: .symbol("infinity"))
            }
        }
    }

    /// Closes the sheet and pushes onto the screen underneath.
    private func leave(to route: WatchRoute) {
        dismiss()
        store.path.append(route)
    }
}

/// The watch and the iPhone, with what each is playing. Choosing one moves the music there.
/// The iPhone's own outputs are not listed: watchOS gives an app no way to change them.
private struct OutputsScreen: View {
    let close: () -> Void
    @Environment(WatchStore.self) private var store

    var body: some View {
        List {
            Button {
                close()
                Task {
                    if store.isPlayingOnWatch {
                        // Already here, so watchOS is asked for another output.
                        await store.watchPlayer.chooseOutput()
                    } else {
                        await store.moveToWatch()
                    }
                }
            } label: {
                DeviceCard(name: "Apple Watch", playing: store.watchPlayer.nowPlaying, icon: watchIcon)
            }
            // Live radio stays on the iPhone.
            .disabled(store.nowPlaying?.isLiveStream == true)
            Button {
                close()
                Task { await store.moveToPhone() }
            } label: {
                DeviceCard(name: "iPhone", playing: store.isPlayingOnWatch ? nil : store.phoneNowPlaying,
                           icon: phoneIcon)
            }
        }
    }

    private var watchIcon: String { store.watchPlayer.nowPlaying?.output?.kind.systemImage ?? "applewatch" }
    private var phoneIcon: String {
        store.isPlayingOnWatch ? "iphone" : store.phoneNowPlaying?.output?.kind.systemImage ?? "iphone"
    }
}

private struct DeviceCard: View {
    let name: String
    let playing: WatchNowPlaying?
    let icon: String

    var body: some View {
        VStack(alignment: .leading, spacing: WatchMetrics.spacing) {
            HStack {
                if let playing {
                    ArtworkSquare(artworkID: playing.artworkID)
                        .frame(width: WatchMetrics.rowArtwork, height: WatchMetrics.rowArtwork)
                }
                Spacer(minLength: 0)
                Image(systemName: icon)
                    .font(.title3)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: WatchMetrics.rowArtwork)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: name)
                    .font(.title3)
                Group {
                    if let playing { Text(playing.title) } else { Text("Not Playing") }
                }
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
        }
        .padding(.vertical, WatchMetrics.spacing)
        .accessibilityElement(children: .combine)
    }
}

extension WatchOutput.Kind {
    var systemImage: String {
        switch self {
        case .phone: "iphone"
        case .airPods: "airpods"
        case .headphones: "headphones"
        case .airPlay: "airplayaudio"
        case .car: "car.fill"
        case .watch: "applewatch"
        case .other: "hifispeaker.fill"
        }
    }
}

/// More from the playing artist, two across.
private struct SuggestionsScreen: View {
    let open: (WatchItem) -> Void
    @Environment(WatchStore.self) private var store
    @State private var list = PagedList<WatchItem>()

    var body: some View {
        ScrollView {
            AlbumGrid(albums: list.elements, open: open)
            if list.isLoading {
                ProgressView()
            } else if let problem = list.problem {
                EmptyMessage(title: problem.title, explanation: problem.explanation)
                Button("Try Again") {
                    Task { await list.reload(fetch: page) }
                }
            } else if list.elements.isEmpty {
                Text("No Albums")
                    .foregroundStyle(.secondary)
            }
        }
        .task {
            if list.elements.isEmpty { await list.reload(fetch: page) }
        }
    }

    private func page(_ offset: Int) async throws -> WatchPage<WatchItem> {
        try await store.items(in: .suggestions, offset: offset)
    }
}
