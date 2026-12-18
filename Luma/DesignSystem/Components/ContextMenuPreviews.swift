// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftSonic
import SwiftUI
import UIKit

// MARK: - Share action

/// "Share" in a context menu: creates a share link on the server, then opens the system share sheet.
struct ContextMenuShareAction: View {
    let itemID: String
    let text: String

    @Environment(\.appContainer) private var container

    var body: some View {
        Button("Share", systemImage: "square.and.arrow.up") {
            guard let container else { return }
            let options = ShareSettings.shared.makeOptions(trackTitle: text)
            Task {
                do {
                    let link = try await ShareService.createShare(id: itemID, options: options,
                                                                  serverService: container.serverService)
                    await ShareSheetPresenter.present(link)
                } catch {
                    container.toastService.showError(error.localizedDescription)
                }
            }
        }
    }
}

/// Presents the share sheet from the app's own view controllers. A `ShareLink` inside a context menu
/// belongs to the menu's transient controller and disappears together with it.
@MainActor
private enum ShareSheetPresenter {
    /// Long enough for the context menu to finish dismissing.
    private static let menuDismissal: Duration = .milliseconds(300)

    static func present(_ link: URL) async {
        try? await Task.sleep(for: menuDismissal)
        guard !Task.isCancelled, let host = frontmostController() else { return }
        let sheet = UIActivityViewController(activityItems: [link], applicationActivities: nil)
        if let popover = sheet.popoverPresentationController {
            // iPad requires an anchor; the menu's row is gone, so use the middle of the screen.
            popover.sourceView = host.view
            popover.sourceRect = CGRect(x: host.view.bounds.midX, y: host.view.bounds.midY, width: 1, height: 1)
        }
        host.present(sheet, animated: true)
    }

    private static func frontmostController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let active = scenes.first { $0.activationState == .foregroundActive }
        var controller = active?.keyWindow?.rootViewController
        while let next = controller?.presentedViewController, !next.isBeingDismissed {
            controller = next
        }
        return controller
    }
}

// MARK: - Long-press previews

/// Frame shared by every long-press preview: artwork on the left, text on the right. The width is fixed
/// because a context menu preview has no container to take its width from.
private struct ContextPreviewCard<Artwork: View, Details: View>: View {
    @ViewBuilder let artwork: Artwork
    @ViewBuilder let details: Details

    var body: some View {
        HStack(spacing: LumaSpacing.m) {
            artwork.frame(width: 112, height: 112)
            details.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(LumaSpacing.m)
        .frame(width: 360)
        .frame(minHeight: 136)
    }
}

/// Preview of an album, playlist or artist. The chevron says that tapping the preview opens the page.
struct CollectionContextPreview: View {
    let coverImage: PlatformImage?
    let coverArtID: String
    let displayName: String
    let displaySubtitle: String
    /// Artists are shown in a circle, everything else as a rounded square.
    var isArtist: Bool = false

    var body: some View {
        ContextPreviewCard {
            CoverArtView(id: coverArtID, size: 224, tier: .thumb,
                         placeholderSystemImage: isArtist ? "person.fill" : "music.note",
                         initialImage: coverImage)
                .aspectRatio(1, contentMode: .fit)
                .clipShape(isArtist ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 12)))
        } details: {
            HStack(spacing: LumaSpacing.s) {
                VStack(alignment: .leading, spacing: LumaSpacing.xs) {
                    Text(displayName).font(.headline).foregroundStyle(.primary).lineLimit(2)
                    if !displaySubtitle.isEmpty {
                        Text(displaySubtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

/// Preview of a song: title, artist and album.
struct SongContextPreview: View {
    let coverImage: PlatformImage?
    let song: DisplayableSong

    var body: some View {
        ContextPreviewCard {
            CoverArtView(id: song.effectiveCoverArtId, size: 224, tier: .thumb,
                         initialImage: coverImage, contentMode: .fit)
                .frame(width: 112, height: 112)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        } details: {
            VStack(alignment: .leading, spacing: LumaSpacing.xs) {
                Text(song.shownTitle).font(.headline).foregroundStyle(.primary).lineLimit(2)
                if let artist = song.shownArtist {
                    Text(artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                if let album = song.shownAlbumName {
                    Text(album).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }
}
