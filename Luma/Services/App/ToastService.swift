// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Where a confirmation toast leads when tapped. It carries plain identifiers only (no model objects), so
/// it is Sendable and can ride along with the toast anywhere. `ToastOverlay` resolves the tap through the
/// app's existing notification-based navigation.
enum ToastAction: Equatable, Sendable {
    case navigateToPlaylist(id: String, name: String, coverArtId: String?)
}

/// Shows one transient message at a time at the bottom of the app. A new toast replaces the current one
/// and restarts the auto-dismiss timer.
@MainActor
@Observable
final class ToastService {

    enum Style {
        case info
        case success
        case error

        var systemImage: String {
            switch self {
            case .info: return "info.circle.fill"
            case .success: return "checkmark.circle.fill"
            case .error: return "exclamationmark.triangle.fill"
            }
        }

        var tint: Color {
            switch self {
            case .info: return .blue
            case .success: return .green
            case .error: return LumaColors.SemanticLabel.destructive
            }
        }
    }

    struct Toast: Identifiable, Equatable {
        let id = UUID()
        let message: String
        /// Optional secondary line (e.g. the playlist name under "1 song added").
        var subtitle: String? = nil
        let style: Style
        let duration: TimeInterval
        /// Optional cover-art id rendered as the leading thumbnail (Apple-Music pill style).
        /// `nil` falls back to the style icon, so plain confirmations keep their look.
        var coverArtId: String? = nil
        /// Optional tap destination. When set, the pill shows a trailing chevron and a tap dismisses
        /// the toast and navigates (resolved in ToastOverlay). `nil` = non-tappable, no chevron.
        var action: ToastAction? = nil
    }

    private(set) var current: Toast?
    private var dismissTask: Task<Void, Never>?

    func show(_ message: String, subtitle: String? = nil, style: Style = .info, duration: TimeInterval = 3.0, coverArtId: String? = nil, action: ToastAction? = nil) {
        dismissTask?.cancel()
        let toast = Toast(
            message: catalogueText(for: message),
            subtitle: subtitle,
            style: style,
            duration: duration,
            coverArtId: coverArtId,
            action: action
        )
        current = toast
        scheduleDismissal(after: duration)
    }

    func showError(_ message: String) {
        show(message, style: .error, duration: 4.0)
    }

    func showSuccess(_ message: String) {
        show(message, style: .success, duration: 2.5)
    }

    /// Confirms a completed action ("Added to queue") in the success style. It can show a cover thumbnail
    /// (`coverArtId`) and a second line (`subtitle`, such as the playlist name), and can be made tappable
    /// with `action`; only the message is required.
    func showConfirmation(_ message: String, subtitle: String? = nil, coverArtId: String? = nil, action: ToastAction? = nil) {
        // A tappable toast stays up longer, so there is time to reach it.
        let visibleFor: TimeInterval = action != nil ? 4.0 : 2.5
        show(message, subtitle: subtitle, style: .success, duration: visibleFor, coverArtId: coverArtId, action: action)
    }

    func dismiss() {
        dismissTask?.cancel()
        fadeOutCurrent()
    }

    /// Looks the message up in the string catalogue in the app's UI language, so callers can pass the
    /// English source text. Text that isn't a catalogue key (server errors, names) comes back as is.
    private func catalogueText(for message: String) -> String {
        let key = String.LocalizationValue(message)
        return String(localized: key, bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }

    private func scheduleDismissal(after duration: TimeInterval) {
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            if Task.isCancelled { return }
            self?.fadeOutCurrent()
        }
    }

    private func fadeOutCurrent() {
        withAnimation(.easeOut(duration: 0.3)) {
            current = nil
        }
    }
}
