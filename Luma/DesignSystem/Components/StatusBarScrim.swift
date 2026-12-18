// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import UIKit

/// Dark top gradient so light status-bar icons stay readable over dark immersive art
/// that bleeds under the safe area. Skipped on light pages (dark status icons).
struct StatusBarScrim: View {
    /// When `true`, page chrome is light → status bar uses dark content; no dark scrim.
    var isLightPage: Bool = false

    var body: some View {
        if isLightPage {
            Color.clear
        } else {
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [
                        Color.black.opacity(0.55),
                        Color.black.opacity(0.28),
                        Color.black.opacity(0.08),
                        Color.clear
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 120)
                .shadow(color: .black.opacity(0.35), radius: 12, y: 4)

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

extension View {
    /// Older systems need a contrast fallback. Modern scroll views use the system soft edge.
    @ViewBuilder
    func lumaStatusBarScrim(isLightPage: Bool = false, isEnabled: Bool = true) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            self
        } else {
            overlay {
                if isEnabled { StatusBarScrim(isLightPage: isLightPage) }
            }
        }
    }

    /// Hides the status bar. From iOS 27 the status bar is a toolbar placement,
    /// and `toolbarVisibility(_:for: .statusBar)` replaces `statusBarHidden()`.
    @ViewBuilder
    func lumaHiddenStatusBar() -> some View {
        if #available(iOS 27.0, *) {
            toolbarVisibility(.hidden, for: .statusBar)
        } else {
            statusBarHidden()
        }
    }

    /// Applies status-bar / nav chrome color scheme for immersive detail pages.
    ///
    /// Modern systems own the bar background and soft edge. Older systems retain
    /// their visible-background contrast fallback for light artwork.
    @ViewBuilder
    func lumaImmersiveStatusBar(
        colorScheme: ColorScheme?,
        scrolledChromeProgress: CGFloat = 0,
        floatingOverArtwork: Bool = false,
        statusBarColorScheme: ColorScheme? = nil,
        navigationBarColorScheme: ColorScheme? = nil
    ) -> some View {
        let statusScheme = statusBarColorScheme ?? colorScheme
        let navigationScheme = navigationBarColorScheme ?? statusScheme
        if #available(iOS 26.0, *) {
            self
                .toolbarBackgroundVisibility(floatingOverArtwork && scrolledChromeProgress == 0 ? .hidden : .automatic, for: .navigationBar)
                // The navigation controller owns status-bar appearance. Match its
                // scheme to the visible top artwork, independently of page content.
                .toolbarColorScheme(navigationScheme, for: .navigationBar)
                .statusBarStyle(for: statusScheme)
        } else {
            let isLight = colorScheme == .light
            let isDark = colorScheme == .dark
            let showBar = isLight || scrolledChromeProgress > 0.05
            let fill: Color = {
                if isLight {
                    return Color.white.opacity(max(0.01, 0.55 * Double(scrolledChromeProgress)))
                }
                if isDark {
                    return Color.black.opacity(0.55 * Double(scrolledChromeProgress))
                }
                return Color.clear
            }()

            self
                .toolbarBackground(showBar ? .visible : .hidden, for: .navigationBar)
                .toolbarBackground(fill, for: .navigationBar)
                .toolbarColorScheme(navigationScheme, for: .navigationBar)
                .statusBarStyle(for: statusScheme)
        }
    }
}

private extension View {
    /// The hidden controller that asks the navigation controller for `scheme`'s status-bar icons.
    @ViewBuilder
    func statusBarStyle(for scheme: ColorScheme?) -> some View {
        background {
            if let scheme {
                StatusBarStyleBridge(style: scheme == .light ? .darkContent : .lightContent)
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// Best-effort status-bar style nudge when the hosting navigation controller asks children.
private struct StatusBarStyleBridge: UIViewControllerRepresentable {
    var style: UIStatusBarStyle

    func makeUIViewController(context: Context) -> StatusBarHostingController {
        let controller = StatusBarHostingController()
        controller.statusBarStyle = style
        controller.view.isUserInteractionEnabled = false
        controller.view.backgroundColor = .clear
        return controller
    }

    func updateUIViewController(_ uiViewController: StatusBarHostingController, context: Context) {
        uiViewController.statusBarStyle = style
    }
}

private final class StatusBarHostingController: UIViewController {
    var statusBarStyle: UIStatusBarStyle = .default {
        didSet {
            setNeedsStatusBarAppearanceUpdate()
            parent?.setNeedsStatusBarAppearanceUpdate()
            navigationController?.setNeedsStatusBarAppearanceUpdate()
        }
    }

    override var preferredStatusBarStyle: UIStatusBarStyle { statusBarStyle }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        setNeedsStatusBarAppearanceUpdate()
        parent?.setNeedsStatusBarAppearanceUpdate()
        navigationController?.setNeedsStatusBarAppearanceUpdate()
    }
}
