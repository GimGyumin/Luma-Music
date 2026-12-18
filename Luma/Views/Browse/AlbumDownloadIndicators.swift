// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

@Observable
final class AlbumTrackDownloadActivity {
    var transfer: DownloadActivity.Transfer?
    var queued = false
}

/// The page owns the subscription. Only the visible badges read their track's observable state.
@Observable
final class AlbumDownloadIndicators {
    @ObservationIgnored private var tracks: [String: AlbumTrackDownloadActivity] = [:]
    @ObservationIgnored private var latest = DownloadActivity()
    @ObservationIgnored private var queued: Set<String> = []
    private(set) var activeAlbumIDs: Set<String> = []

    func update(_ snapshot: DownloadActivity) {
        var affected = Set(latest.transfers.keys).union(snapshot.transfers.keys)
        let albumIDs = Set(snapshot.pendingByAlbum.keys)
        if activeAlbumIDs != albumIDs { activeAlbumIDs = albumIDs }
        if latest.pendingByAlbum != snapshot.pendingByAlbum {
            let updated = snapshot.pendingByAlbum.values.reduce(into: Set<String>()) { $0.formUnion($1) }
            affected.formUnion(queued.symmetricDifference(updated))
            queued = updated
        }
        latest = snapshot
        for id in affected {
            guard let cell = tracks[id] else { continue }
            let transfer = snapshot.transfers[id]
            if cell.transfer != transfer { cell.transfer = transfer }
            let isQueued = queued.contains(id)
            if cell.queued != isQueued { cell.queued = isQueued }
        }
    }

    func track(_ id: String) -> AlbumTrackDownloadActivity {
        if let existing = tracks[id] { return existing }
        let cell = AlbumTrackDownloadActivity()
        cell.transfer = latest.transfers[id]
        cell.queued = queued.contains(id)
        tracks[id] = cell
        return cell
    }
}

struct AlbumTrackDownloadBadge: View {
    let activity: AlbumTrackDownloadActivity
    let downloaded: Bool
    let queued: Bool
    let primary: Color
    let secondary: Color

    var body: some View {
        AlbumDownloadGlyph(
            status: downloaded ? .complete : (activity.transfer != nil || activity.queued || queued
                ? .progress(min(0.99, activity.transfer?.fraction ?? 0)) : .none),
            primary: primary, secondary: secondary, isAlbum: false
        )
        .frame(width: 18)
    }
}

struct AlbumDownloadButton: View {
    let indicators: AlbumDownloadIndicators
    let albumID: String
    let trackIDs: [String]
    let completed: Set<String>
    let starting: Bool
    let online: Bool
    let primary: Color
    let secondary: Color
    let fill: Color
    let size: CGFloat
    let start: () -> Void
    let cancel: () -> Void
    let remove: () -> Void

    var body: some View {
        let done = !trackIDs.isEmpty && trackIDs.allSatisfy { completed.contains($0) }
        let active = starting || indicators.activeAlbumIDs.contains(albumID)
        let status: AlbumDownloadGlyph.Status = if done {
            .complete
        } else if active {
            .progress(progress)
        } else {
            .none
        }
        Button {
            if done { remove() }
            else if active { cancel() }
            else { start() }
        } label: {
            AlbumDownloadGlyph(status: status, primary: primary, secondary: secondary, isAlbum: true)
                .albumTransportCircle(ink: primary, fill: fill, side: size)
        }
        .buttonStyle(.plain)
        .disabled(!done && !active && (!online || trackIDs.isEmpty))
        .accessibilityLabel(done ? Text("Remove Download") : active ? Text("Cancel Download") : Text("Download"))
    }

    private var progress: Double {
        let snapshot = DownloadActivity(transfers: Dictionary(trackIDs.compactMap { id in
            indicators.track(id).transfer.map { (id, $0) }
        }, uniquingKeysWith: { first, _ in first }))
        return snapshot.albumProgress(songIDs: trackIDs, completed: completed)
    }
}

extension View {
    func albumTransportCircle(ink: Color, fill: Color, side: CGFloat) -> some View {
        self
            .font(.lumaDetailTitle)
            .foregroundStyle(ink)
            .frame(width: side, height: side)
            .background(fill, in: Circle())
            .contentShape(Circle())
    }
}

struct AlbumDownloadGlyph: View {
    enum Status: Equatable {
        case none, progress(Double), complete
    }

    let status: Status
    let primary: Color
    let secondary: Color
    let isAlbum: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showingRing = false
    @State private var showingComplete = false
    @State private var fraction = 0.0
    @State private var revision = 0

    init(status: Status, primary: Color, secondary: Color, isAlbum: Bool) {
        self.status = status
        self.primary = primary
        self.secondary = secondary
        self.isAlbum = isAlbum
        _showingComplete = State(initialValue: status == .complete)
        if case .progress(let value) = status {
            _showingRing = State(initialValue: true)
            _fraction = State(initialValue: value)
        }
    }

    private var diameter: CGFloat { isAlbum ? 30 : 15 }

    var body: some View {
        ZStack {
            if showingRing {
                ZStack {
                    Circle().strokeBorder(secondary.opacity(0.34), lineWidth: isAlbum ? 2 : 2.2)
                    Circle()
                        .inset(by: isAlbum ? 1 : 1.1)
                        .trim(from: 0, to: fraction)
                        .stroke(primary, style: StrokeStyle(lineWidth: isAlbum ? 2 : 2.2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .opacity(fraction > 0 ? 1 : 0)
                    if isAlbum {
                        RoundedRectangle(cornerRadius: 2.5)
                            .fill(primary)
                            .frame(width: 10, height: 10)
                    }
                }
                .transition(.opacity)
            } else if showingComplete {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: isAlbum ? 25 : 15, weight: .medium))
                    .foregroundStyle(isAlbum ? primary : secondary)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    .accessibilityLabel(Text("Downloaded"))
            } else if isAlbum {
                Image(systemName: "arrow.down")
                    .font(.lumaDetailTitle)
                    .foregroundStyle(primary)
                    .transition(.opacity)
            }
        }
        .frame(width: diameter, height: diameter)
        .onChange(of: status, initial: true) { _, next in apply(next) }
        .accessibilityLabel(accessibilityText)
        .accessibilityHidden(isAlbum || status == .none)
    }

    private var accessibilityText: Text {
        switch status {
        case .none: Text("Download")
        case .progress(let value): value > 0 ? Text("Downloading") : Text("Waiting to Download")
        case .complete: Text("Downloaded")
        }
    }

    private func apply(_ next: Status) {
        revision &+= 1
        let change = revision
        let fade: Animation? = reduceMotion ? nil : .easeOut(duration: 0.15)
        switch next {
        case .none:
            withAnimation(fade) {
                showingRing = false
                showingComplete = false
            }
            fraction = 0
        case .progress(let value):
            if !showingRing {
                fraction = 0
                withAnimation(fade) {
                    showingRing = true
                    showingComplete = false
                }
            }
            withAnimation(value > fraction && !reduceMotion ? .linear(duration: 0.12) : nil) {
                fraction = value
            }
        case .complete:
            if showingRing, !reduceMotion {
                withAnimation(.easeOut(duration: 0.14), completionCriteria: .logicallyComplete) {
                    fraction = 1
                } completion: {
                    guard change == revision else { return }
                    withAnimation(fade) {
                        showingRing = false
                        showingComplete = true
                    }
                }
            } else {
                showingRing = false
                showingComplete = true
            }
        }
    }
}
