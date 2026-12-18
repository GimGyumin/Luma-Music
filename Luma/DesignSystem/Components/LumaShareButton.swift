// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import OSLog
import SwiftSonic
import SwiftUI
import UIKit

/// Creates a share link on the server for an item, then opens the system share sheet with it.
struct LumaShareButton: View {
    enum Style {
        /// Icon and label, for menus.
        case menu
        /// Icon only, next to the ellipsis over artwork. iOS 26 draws a plain glyph on the toolbar's
        /// glass; earlier systems get the shadowed glyph.
        case circle(foreground: Color, size: CGFloat = 34)
    }

    let itemID: String
    var style: Style = .menu
    /// Read when tapped, so it follows the current share settings.
    let options: () -> ShareOptions

    @Environment(\.appContainer) private var container
    @State private var isCreatingLink = false
    @State private var errorMessage: String?

    var body: some View {
        Button {
            guard !isCreatingLink else { return }
            isCreatingLink = true
            Task { await share() }
        } label: {
            label
        }
        .disabled(isCreatingLink)
        .alert(
            String(localized: "Share Error", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale, comment: "Alert title: share error"),
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }),
            presenting: errorMessage
        ) { _ in
            Button(String(localized: "OK", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale, comment: "Dismiss button")) {}
        } message: {
            Text($0)
        }
    }

    @ViewBuilder
    private var label: some View {
        let title = String(localized: "Share", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale, comment: "Share button")
        switch style {
        case .menu:
            Label {
                Text(isCreatingLink
                     ? String(localized: "Creating Link…", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale, comment: "Share button: creating share link progress")
                     : title)
            } icon: {
                if isCreatingLink { ProgressView() } else { symbol }
            }
        case .circle(let foreground, let size):
            Group {
                if isCreatingLink { ProgressView().controlSize(.small) } else { symbol }
            }
            .accessibilityLabel(Text(title))
            .lumaArtworkToolbarGlyph(ink: foreground, size: size, pointSize: size > 34 ? 20 : 17, weight: .regular)
        }
    }

    private var symbol: some View { Image(systemName: "square.and.arrow.up") }

    private func share() async {
        defer { isCreatingLink = false }
        do {
            guard let container else { throw ShareError.invalidShareURL }
            let link = try await ShareService.createShare(id: itemID, options: options(),
                                                          serverService: container.serverService)
            presentShareSheet(for: link)
        } catch {
            Logger.share.error("Creating a share link failed: \(error.logSummary, privacy: .public)")
            errorMessage = error.localizedDescription
        }
    }
}

/// Presented with UIKit because the button often sits in a menu, which is gone once the link is ready.
private func presentShareSheet(for link: URL) {
    let scene = UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .first { $0.activationState == .foregroundActive }
    guard var presenter = scene?.keyWindow?.rootViewController else {
        Logger.share.error("No window to present the share sheet from")
        return
    }
    while let next = presenter.presentedViewController { presenter = next }
    let sheet = UIActivityViewController(activityItems: [link.absoluteString], applicationActivities: nil)
    sheet.popoverPresentationController?.sourceView = presenter.view
    presenter.present(sheet, animated: true)
}

private extension Logger {
    static let share = Logger(subsystem: "app.luma", category: "ShareButton")
}
