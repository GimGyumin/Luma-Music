// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// The first screen, laid out like Music on Apple Watch: Home, Radio, Library and Search,
/// with the waveform button to what is playing.
struct RootScreen: View {
    @Environment(WatchStore.self) private var store

    var body: some View {
        @Bindable var store = store
        NavigationStack(path: $store.path) {
            List {
                NavigationLink(value: WatchRoute.home) {
                    MenuRow(title: "Home", icon: .symbol("house.fill"))
                }
                NavigationLink(value: WatchRoute.browse(.radio, title: nil)) {
                    MenuRow(title: "Radio", icon: .symbol("dot.radiowaves.left.and.right"))
                }
                NavigationLink(value: WatchRoute.library) {
                    MenuRow(title: "Library", icon: .noteStack)
                }
                TextFieldLink {
                    MenuRow(title: "Search", icon: .symbol("magnifyingglass"))
                } onSubmit: { text in
                    let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !query.isEmpty else { return }
                    store.path.append(.browse(.search(query), title: query))
                }
            }
            .musicTitle(Text("Music"))
            .nowPlayingButton()
            .navigationDestination(for: WatchRoute.self) { route in
                switch route {
                case .home: HomeScreen()
                case .library: LibraryScreen()
                case .nowPlaying: NowPlayingScreen()
                case .upNext: UpNextScreen()
                case .downloads: DownloadsScreen()
                case .saved(let collection): SavedCollectionScreen(collection: collection)
                case .browse(let source, let title): BrowseScreen(source: source, title: title)
                case .tracks(let collection, let title): TrackListScreen(collection: collection, title: title)
                case .album(let id): AlbumScreen(id: id)
                case .artist(let id): ArtistScreen(id: id)
                }
            }
        }
        .problemAlert($store.commandProblem)
    }
}

/// The songs on the iPhone's server: everything that is browsed rather than suggested.
struct LibraryScreen: View {
    @Environment(WatchStore.self) private var store

    var body: some View {
        List {
            NavigationLink(value: WatchRoute.browse(.playlists, title: nil)) {
                MenuRow(title: "Playlists", icon: .noteList)
            }
            NavigationLink(value: WatchRoute.browse(.artists, title: nil)) {
                MenuRow(title: "Artists", icon: .symbol("music.mic"))
            }
            NavigationLink(value: WatchRoute.browse(.albums, title: nil)) {
                MenuRow(title: "Albums", icon: .symbol("square.stack.fill"))
            }
            NavigationLink(value: WatchRoute.tracks(.favorites, title: nil)) {
                MenuRow(title: "Favorites", icon: .symbol("star.fill"))
            }
            Button {
                store.playSmartShuffle()
            } label: {
                MenuRow(title: "Smart Shuffle", icon: .symbol("shuffle"))
            }
            NavigationLink(value: WatchRoute.downloads) {
                MenuRow(title: "Downloaded", icon: .symbol("arrow.down.circle.fill"))
            }
        }
        .musicTitle(Text("Library"))
        .nowPlayingButton()
    }
}

/// A tall row with a symbol, as Music's menus use.
struct MenuRow: View {
    let title: LocalizedStringKey
    let icon: MenuIcon

    var body: some View {
        HStack(spacing: WatchMetrics.menuIconSpacing) {
            MenuIconView(icon: icon)
                .frame(width: WatchMetrics.menuIconWidth)
                .accessibilityHidden(true)
            Text(title)
        }
        .frame(maxWidth: .infinity, minHeight: WatchMetrics.menuRowHeight, alignment: .leading)
    }
}

/// The waveform at the top trailing corner that leads to what is playing.
private struct NowPlayingButton: ViewModifier {
    @Environment(WatchStore.self) private var store
    @Environment(\.isLuminanceReduced) private var isDimmed

    func body(content: Content) -> some View {
        content.toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    store.showNowPlaying()
                } label: {
                    Image(systemName: "waveform")
                        .symbolEffect(.variableColor.iterative, isActive: isPlaying && !isDimmed)
                }
                .overlay { progress }
                .accessibilityLabel(Text("Now Playing"))
            }
        }
    }

    private var isPlaying: Bool { store.nowPlaying?.isPlaying == true }

    /// How far through the song, around the button as in Music.
    @ViewBuilder
    private var progress: some View {
        if let playing = store.nowPlaying, !playing.isLiveStream {
            TimelineView(.periodic(from: .now, by: isPlaying ? 1 : 60)) { timeline in
                ProgressView(value: playing.progress(at: timeline.date))
                    .progressViewStyle(.circular)
                    .tint(.white)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

extension View {
    /// Says what went wrong, and forgets it once read.
    func problemAlert(_ problem: Binding<WatchProblem?>) -> some View {
        alert(
            Text(problem.wrappedValue?.title ?? "Unable to Load"),
            isPresented: Binding(get: { problem.wrappedValue != nil }, set: { if !$0 { problem.wrappedValue = nil } }),
            presenting: problem.wrappedValue
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { problem in
            Text(problem.explanation)
        }
    }

    /// Music's titles are large and at the leading edge. The accent colour keeps them white.
    func musicTitle(_ title: Text) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.large)
    }

    func nowPlayingButton() -> some View {
        modifier(NowPlayingButton())
    }
}
