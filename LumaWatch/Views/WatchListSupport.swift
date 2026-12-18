// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Observation
import SwiftUI

/// The watch's measurements, kept in one place as the iPhone app does with its design tokens.
enum WatchMetrics {
    static let spacing: CGFloat = 4
    static let rowSpacing: CGFloat = 8
    static let rowArtwork: CGFloat = 32
    /// The larger covers of an artist's page.
    static let detailArtwork: CGFloat = 50
    static let rowCornerRadius: CGFloat = 6
    static let menuRowHeight: CGFloat = 54
    static let menuIconWidth: CGFloat = 26
    static let menuIconHeight: CGFloat = 20
    static let menuIconSpacing: CGFloat = 8
    static let cardHeight: CGFloat = 60
    static let artworkCornerRadius: CGFloat = 8
    static let placeholderInset: CGFloat = 0.24
    static let badgeSize: CGFloat = 14
    static let badgeNoteWidth: CGFloat = 7
    static let badgeNoteHeight: CGFloat = 9
    static let homeAlbums = 10
    static let rowPixels = 112
    static let gridPixels = 176
    static let coverPixels = 320
    static let coverWidth: CGFloat = 0.56
    static let portraitWidth: CGFloat = 0.8
    static let numberWidth: CGFloat = 28
    static let topSongs = 4
}

/// A list the iPhone sends one page at a time.
@MainActor
@Observable
final class PagedList<Element: Codable & Hashable & Identifiable & Sendable> {
    private(set) var elements: [Element] = []
    private(set) var problem: WatchProblem?
    private(set) var isLoading = false
    private var nextOffset: Int?
    /// Lets a newer reload discard the replies of an older one.
    private var generation = 0

    typealias Fetch = (Int) async throws -> WatchPage<Element>

    func reload(fetch: Fetch) async {
        generation += 1
        await load(offset: 0, fetch: fetch, generation: generation)
    }

    func loadMoreIfLast(_ element: Element, fetch: @escaping Fetch) {
        guard element.id == elements.last?.id, let nextOffset, !isLoading else { return }
        let generation = generation
        Task { await load(offset: nextOffset, fetch: fetch, generation: generation) }
    }

    private func load(offset: Int, fetch: Fetch, generation: Int) async {
        isLoading = true
        problem = nil
        do {
            let page = try await fetch(offset)
            guard generation == self.generation else { return }
            elements = offset == 0 ? page.elements : elements + page.elements
            nextOffset = page.nextOffset
        } catch {
            guard generation == self.generation, !Task.isCancelled else { return }
            problem = WatchProblem(error)
        }
        isLoading = false
    }
}

/// The row under a list: loading, a problem with a retry, or nothing there.
struct ListStatusRow<Element: Codable & Hashable & Identifiable & Sendable>: View {
    let list: PagedList<Element>
    let emptyTitle: LocalizedStringKey
    let retry: () async -> Void

    var body: some View {
        if list.isLoading {
            ProgressView()
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
        } else if let problem = list.problem {
            VStack(alignment: .leading) {
                Text(problem.title)
                    .font(.headline)
                Text(problem.explanation)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .listRowBackground(Color.clear)
            Button("Try Again") {
                Task { await retry() }
            }
        } else if list.elements.isEmpty {
            Text(emptyTitle)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
        }
    }
}

struct WatchRow: View {
    let title: String
    let subtitle: String?
    let artworkID: String?
    var isRound = false
    var artworkSize = WatchMetrics.rowArtwork
    @Environment(WatchStore.self) private var store

    var body: some View {
        HStack(spacing: WatchMetrics.rowSpacing) {
            Group {
                if let artworkID, let image = store.artwork[artworkID] {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else if isRound {
                    Image(systemName: "music.mic")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.quaternary)
                } else {
                    MusicPlaceholderArtwork()
                }
            }
            .frame(width: artworkSize, height: artworkSize)
            .clipShape(RoundedRectangle(cornerRadius: isRound ? artworkSize / 2 : WatchMetrics.rowCornerRadius))
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .lineLimit(2)
                if let subtitle {
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .task(id: artworkID) {
            await store.loadArtwork(artworkID, pixels: WatchMetrics.rowPixels)
        }
    }
}

struct TrackRow: View {
    let track: WatchTrack
    let isCurrent: Bool

    var body: some View {
        HStack(spacing: WatchMetrics.rowSpacing) {
            VStack(alignment: .leading, spacing: 0) {
                Text(track.title)
                    .lineLimit(2)
                if let artist = track.artist {
                    Text(artist)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if isCurrent {
                Image(systemName: "speaker.wave.2.fill")
                    .foregroundStyle(.tint)
                    .accessibilityLabel(Text("Now Playing"))
            }
        }
    }
}

extension WatchProblem {
    var title: LocalizedStringKey {
        switch self {
        case .cannotPlay: "Unable to Play"
        case .unreachable: "iPhone Not Connected"
        case .phone(.notReady): "Open Luma on iPhone"
        case .phone(.signedOut): "Not Signed In"
        case .phone(.unavailable): "Unable to Load"
        case .phone(.notFound): "List Changed"
        case .phone(.noSimilar): "No Similar Music"
        }
    }

    var explanation: LocalizedStringKey {
        switch self {
        case .cannotPlay: "Check your Apple Watch’s connection to the server."
        case .unreachable: "Keep your iPhone nearby and try again."
        case .phone(.notReady): "Open Luma on your iPhone, then try again."
        case .phone(.signedOut): "Sign in to your server in Luma on your iPhone."
        case .phone(.unavailable): "Check your iPhone’s connection to the server."
        case .phone(.notFound): "Try again."
        case .phone(.noSimilar): "Try again while another song plays."
        }
    }
}
