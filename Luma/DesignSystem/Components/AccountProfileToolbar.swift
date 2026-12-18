// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import UIKit

/// Trailing profile control that opens the Luma Account sheet (iOS).
/// App preferences live in Luma's in-app settings screen.
///
/// Shown on Home only. Uses `.inlineLarge` so the title sits on the same
/// horizontal band as the account button, as in Music.
struct AccountProfileToolbarModifier: ViewModifier {
    var isVisible: Bool = true
    /// Hides the button while the page is scrolled. Read only here, so a change
    /// updates the toolbar and not the view that owns the header.
    var header: RootHeaderState?
    var opensSettings: Bool = false
    var usesInlineTitle: Bool = false
    @State private var localDestination: AccountSheetPresentation.Destination?
    @Environment(\.appContainer) private var container
    @Environment(AccountSheetPresentation.self) private var accountPresentation: AccountSheetPresentation?
    @Environment(\.tabBarPlacement) private var tabBarPlacement

    /// While the tab view shows its sidebar, the account lives in the sidebar
    /// footer, so a second profile control in the content toolbar is redundant.
    /// The placement comes from the tab view itself, so this follows the
    /// window (rotation, Split View, Stage Manager) rather than the device.
    private var showsToolbarButton: Bool {
        isVisible && header?.isScrolled != true && tabBarPlacement != .sidebar
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        content
            .toolbarTitleDisplayMode(usesInlineTitle ? .inline : .inlineLarge)
            .lumaSoftTopScrollEdge()
            .toolbar {
                if showsToolbarButton {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            guard container?.serverState.isSigningOut != true else { return }
                            let destination = AccountSheetPresentation.Destination.profile(
                                serverState: container?.serverState, opensSettings: opensSettings
                            )
                            if let accountPresentation {
                                accountPresentation.destination = destination
                            } else {
                                localDestination = destination
                            }
                        } label: {
                            // Same label as Home's account button; the toolbar
                            // owns the glass, size, ink and hit target.
                            Image(systemName: "person.crop.circle.fill")
                                .font(.title2)
                                .symbolRenderingMode(.hierarchical)
                        }
                        .accessibilityLabel(opensSettings ? String(localized: "Settings", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale) : String(localized: "Account", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                        .accessibilityIdentifier("luma.account.profile")
                    }
                }
            }
            .sheet(item: $localDestination) { destination in
                AccountSheetContent(destination: destination, container: container)
            }
    }
}

/// Scroll-edge hysteresis for the shared root header.
///
/// A single 0-point threshold chatters during the top bounce; a small band keeps the
/// header stable while the user drags and makes the restoration boundary explicit.
/// Whether a root page has scrolled away from its header.
///
/// A reference type on purpose: as `@State` on the tab view, every change rebuilt
/// all tabs and Home's shelves at the moment the profile button came or went, which
/// dropped frames. Only the header and toolbar modifiers may read it in `body`.
@Observable @MainActor
final class RootHeaderState {
    var isScrolled = false
}

enum RootHeaderScrollPolicy {
    static let hideThreshold: CGFloat = 8
    /// Start the restore slightly before the exact top so the profile is present
    /// when the bar settles, not after it.
    static let restoreThreshold: CGFloat = 6

    /// Returns the new scrolled state, or `nil` when the current state should be kept.
    static func nextState(isScrolled: Bool, offset: CGFloat) -> Bool? {
        if isScrolled {
            return offset <= restoreThreshold ? false : nil
        }
        return offset > hideThreshold ? true : nil
    }
}

/// Keep the navigation container and its safe area alive while removing only root chrome.
/// The same scroll state controls the title and the root's toolbar items, including their glass.
///
/// Both directions are immediate. Restoring used to wait for the scroll to settle,
/// which left the profile button missing after the page was already at the top.
private struct RootHeaderScrollModifier: ViewModifier {
    let header: RootHeaderState
    let enabled: Bool

    @ViewBuilder func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { _, offset in
                guard enabled,
                      let next = RootHeaderScrollPolicy.nextState(isScrolled: header.isScrolled, offset: offset) else { return }
                header.isScrolled = next
            }
            .onChange(of: enabled) { _, enabled in
                if !enabled, header.isScrolled { header.isScrolled = false }
            }
            .toolbar(removing: enabled && header.isScrolled ? .title : nil)
            .toolbarBackgroundVisibility(enabled && header.isScrolled ? .hidden : .automatic, for: .navigationBar)
    }
}

/// Toolbar items that leave with the header while the page is scrolled.
private struct RootHeaderToolbarModifier<Items: ToolbarContent>: ViewModifier {
    let header: RootHeaderState
    let items: Items

    func body(content: Content) -> some View {
        content.toolbar {
            if !header.isScrolled { items }
        }
    }
}

extension View {
    func lumaScrollingRootHeader(_ header: RootHeaderState, enabled: Bool = true) -> some View {
        modifier(RootHeaderScrollModifier(header: header, enabled: enabled))
    }

    func lumaRootHeaderToolbar<Items: ToolbarContent>(
        _ header: RootHeaderState, @ToolbarContentBuilder items: () -> Items
    ) -> some View {
        modifier(RootHeaderToolbarModifier(header: header, items: items()))
    }

    /// Root tab title + trailing actions on one row (Library’s custom toolbar).
    func lumaRootTabTitleAlignment() -> some View {
        toolbarTitleDisplayMode(.inlineLarge)
            .lumaSoftTopScrollEdge()
    }
}
