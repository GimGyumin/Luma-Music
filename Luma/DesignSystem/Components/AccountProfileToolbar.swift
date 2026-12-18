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
        isVisible && tabBarPlacement != .sidebar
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
    @Binding var isScrolled: Bool
    let enabled: Bool

    @ViewBuilder func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { _, offset in
                guard enabled,
                      let next = RootHeaderScrollPolicy.nextState(isScrolled: isScrolled, offset: offset) else { return }
                isScrolled = next
            }
            .onChange(of: enabled) { _, enabled in
                if !enabled { isScrolled = false }
            }
            .toolbar(removing: enabled && isScrolled ? .title : nil)
            .toolbarBackgroundVisibility(enabled && isScrolled ? .hidden : .automatic, for: .navigationBar)
    }
}

extension View {
    func lumaScrollingRootHeader(isScrolled: Binding<Bool>, enabled: Bool = true) -> some View {
        modifier(RootHeaderScrollModifier(isScrolled: isScrolled, enabled: enabled))
    }

    /// Root tab title + trailing actions on one row (Library’s custom toolbar).
    func lumaRootTabTitleAlignment() -> some View {
        toolbarTitleDisplayMode(.inlineLarge)
            .lumaSoftTopScrollEdge()
    }
}
