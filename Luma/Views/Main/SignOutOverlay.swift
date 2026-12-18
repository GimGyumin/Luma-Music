// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import UIKit

extension View {
    /// Covers the whole scene while an account signs out. Sign-out starts from a
    /// sheet, so an overlay inside this view tree would leave that sheet on top.
    func signOutOverlay(isPresented: Bool) -> some View {
        background(SignOutOverlayHost(isPresented: isPresented).accessibilityHidden(true))
    }
}

private struct SignOutOverlayHost: UIViewRepresentable {
    let isPresented: Bool

    func makeUIView(context: Context) -> AnchorView { AnchorView() }

    func updateUIView(_ view: AnchorView, context: Context) {
        view.isPresented = isPresented
    }

    static func dismantleUIView(_ view: AnchorView, coordinator: ()) {
        view.isPresented = false
    }

    final class AnchorView: UIView {
        private var overlay: UIWindow?
        var isPresented = false {
            didSet { update() }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            update()
        }

        private func update() {
            guard isPresented, let window, let scene = window.windowScene else {
                guard overlay != nil else { return }
                overlay?.isHidden = true
                overlay = nil
                UIAccessibility.post(notification: .screenChanged, argument: nil)
                return
            }
            guard overlay == nil else { return }
            let cover = UIWindow(windowScene: scene)
            cover.windowLevel = .alert + 1
            cover.overrideUserInterfaceStyle = window.traitCollection.userInterfaceStyle
            cover.accessibilityViewIsModal = true
            cover.rootViewController = UIHostingController(rootView: SignOutProgressView())
            cover.isHidden = false
            overlay = cover
            UIAccessibility.post(notification: .screenChanged, argument: cover.rootViewController?.view)
        }
    }
}

private struct SignOutProgressView: View {
    var body: some View {
        ProgressView(String(localized: "Signing Out…", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            .controlSize(.large)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { PlatformColors.systemBackground.ignoresSafeArea() }
            .accessibilityIdentifier("luma.account.signing-out")
    }
}
