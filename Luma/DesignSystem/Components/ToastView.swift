// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

// MARK: - Toast view

/// The floating confirmation pill: an optional artwork thumbnail (or the style glyph), one or two
/// lines of text, and a disclosure chevron when tapping the pill leads somewhere.
struct ToastView: View {
    let toast: ToastService.Toast

    var body: some View {
        HStack(spacing: LumaSpacing.s) {
            leadingBadge
            messageLines
            if isTappable {
                disclosureChevron
            }
        }
        .padding(.horizontal, LumaSpacing.m)
        .padding(.vertical, LumaSpacing.s)
        .background {
            RoundedRectangle(cornerRadius: LumaCornerRadius.large)
                .fill(.regularMaterial)
        }
        .shadow(radius: 8, y: 2)
        .padding(.horizontal, LumaSpacing.l)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    /// A toast with an attached destination is the only kind the user can tap.
    private var isTappable: Bool { toast.action != nil }

    /// Title plus the optional secondary line, both capped at two lines.
    private var messageLines: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(toast.message)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(LumaColors.SemanticLabel.primary)
                .lineLimit(2)
            if let secondLine = toast.subtitle {
                Text(secondLine)
                    .font(.footnote)
                    .foregroundStyle(LumaColors.SemanticLabel.secondary)
                    .lineLimit(2)
            }
        }
        .multilineTextAlignment(.leading)
    }

    /// Trailing hint that the pill opens something (for example the playlist a song was added to).
    private var disclosureChevron: some View {
        Image(systemName: "chevron.forward")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(LumaColors.SemanticLabel.tertiary)
            .padding(.leading, LumaSpacing.s)
    }

    /// Artwork when the toast names a cover, otherwise the glyph of its style, so plain
    /// confirmations such as "Pinned to Home" look the way they always did.
    @ViewBuilder
    private var leadingBadge: some View {
        if let artworkId = toast.coverArtId {
            CoverArtView(id: artworkId, size: 120)
                .frame(width: 34, height: 34)
                .clipShape(RoundedRectangle(cornerRadius: LumaCornerRadius.standard))
        } else {
            Image(systemName: toast.style.systemImage)
                .foregroundStyle(toast.style.tint)
        }
    }
}

// MARK: - Overlay modifier

/// Pins the current toast to the bottom edge of the content it modifies.
struct ToastOverlay: ViewModifier {
    @Environment(ToastService.self) private var toastService
    @Environment(\.appContainer) private var container

    /// Same condition the tab view uses to decide whether the mini player bar is showing.
    private var isMiniPlayerShowing: Bool {
        guard let player = container?.playerState else { return false }
        return player.currentTrack != nil || player.isLiveStream
    }

    /// Lifts the pill just clear of the mini player while it is showing; otherwise it only keeps
    /// a small gap above the tab bar or home indicator.
    private var toastBottomPadding: CGFloat {
        guard isMiniPlayerShowing else { return LumaSpacing.l }
        return LumaSpacing.miniPlayerBottomMargin + LumaSpacing.s
    }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let shown = toastService.current {
                    ToastView(toast: shown)
                        .padding(.bottom, toastBottomPadding)
                        .id(shown.id)
                        // A toast without a destination lets touches fall through to whatever is
                        // underneath; only actionable ones take part in hit testing.
                        .allowsHitTesting(shown.action != nil)
                        .onTapGesture { open(shown) }
                }
            }
            .animation(.spring(response: 0.4, dampingFraction: 0.8), value: toastService.current)
    }

    /// Dismisses an actionable toast and then routes through the app's notification-based
    /// navigation, the same mechanism the artist links use.
    private func open(_ shown: ToastService.Toast) {
        guard let destination = shown.action else { return }
        toastService.dismiss()
        switch destination {
        case .navigateToPlaylist(let playlistId, let playlistName, let artworkId):
            postNavigateToPlaylist(playlistId: playlistId, name: playlistName, coverArtId: artworkId)
        }
    }
}

extension View {
    func toastOverlay() -> some View {
        modifier(ToastOverlay())
    }
}
