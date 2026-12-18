// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// The frame an album and an artist share: the picture with Play and More under it, and the
/// list one turn of the crown below, over the picture's colour.
struct DetailPages<Cover: View, Caption: View, Rows: View>: View {
    let artworkID: String?
    let play: () -> Void
    let showMore: () -> Void
    @ViewBuilder let cover: Cover
    @ViewBuilder let caption: Caption
    @ViewBuilder let rows: Rows
    @Environment(WatchStore.self) private var store

    var body: some View {
        TabView {
            cover
                .accessibilityHidden(true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .toolbar {
                    ToolbarItemGroup(placement: .bottomBar) {
                        Button("Play", systemImage: "play.fill", action: play)
                        caption
                            .frame(maxWidth: .infinity)
                        Button("More", systemImage: "ellipsis", action: showMore)
                    }
                }
            List { rows }
        }
        .tabViewStyle(.verticalPage)
        .containerBackground(background.gradient, for: .navigation)
        .nowPlayingButton()
        .task(id: artworkID) {
            await store.loadArtwork(artworkID, pixels: WatchMetrics.coverPixels)
        }
    }

    private var background: Color {
        artworkID.flatMap { store.artwork[$0] }?.averageColor ?? .gray.opacity(0.4)
    }
}

/// One line that moves sideways when it is too long to read whole, as in Music.
struct ScrollingLine: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    var body: some View {
        if reduceMotion || isLuminanceReduced {
            Text(text)
                .lineLimit(1)
        } else {
            ViewThatFits(in: .horizontal) {
                Text(text)
                    .lineLimit(1)
                MovingLine(text: text)
            }
        }
    }
}

private struct MovingLine: View {
    private static let gap = "        "
    private static let speed: CGFloat = 28
    private static let rest: Double = 2

    let text: String
    @State private var loopWidth: CGFloat = 0
    @State private var offset: CGFloat = 0

    var body: some View {
        // Takes the room there is, and lets the line run out of it.
        Text(text)
            .lineLimit(1)
            .hidden()
            .frame(minWidth: 0, maxWidth: .infinity)
            .overlay(alignment: .leading) {
                Text(text + Self.gap + text)
                    .fixedSize()
                    .offset(x: offset)
                    .background {
                        Text(text + Self.gap)
                            .fixedSize()
                            .hidden()
                            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { loopWidth = $0 }
                    }
                    .accessibilityLabel(text)
            }
            .clipped()
            .task(id: loopWidth) {
                offset = 0
                guard loopWidth > 0 else { return }
                let seconds = Double(loopWidth / Self.speed)
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(Self.rest))
                    guard !Task.isCancelled else { return }
                    withAnimation(.linear(duration: seconds)) { offset = -loopWidth }
                    try? await Task.sleep(for: .seconds(seconds))
                    // The second copy now stands where the first began.
                    offset = 0
                }
            }
    }
}

/// What stands in for a page while it loads, or when it cannot.
struct PageStatus: View {
    let problem: WatchProblem?
    let retry: () async -> Void

    var body: some View {
        if let problem {
            ScrollView {
                EmptyMessage(title: problem.title, explanation: problem.explanation)
                Button("Try Again") {
                    Task { await retry() }
                }
            }
        } else {
            ProgressView()
        }
    }
}

private extension UIImage {
    /// The picture drawn onto a single pixel, darkened so white text stays readable on it.
    var averageColor: Color? {
        guard let cgImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .medium
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let level = 0.55 / 255
        return Color(red: Double(pixel[0]) * level, green: Double(pixel[1]) * level, blue: Double(pixel[2]) * level)
    }
}

extension WatchItem {
    var yearText: String? {
        guard let year, year > 0,
              let date = Calendar(identifier: .gregorian).date(from: DateComponents(year: year, month: 7)) else { return nil }
        return date.formatted(.dateTime.year())
    }
}

extension WatchShelf.Kind {
    var title: LocalizedStringKey {
        switch self {
        case .albums: "Albums"
        case .singles: "Singles & EPs"
        case .live: "Live Albums"
        case .compilations: "Compilations"
        case .featuring: "Featured On"
        }
    }
}
