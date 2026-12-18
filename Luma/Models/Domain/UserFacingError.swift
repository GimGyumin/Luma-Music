// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// The small set of failures the UI knows how to explain, each with a localized message and,
/// where something can be done about it, a localized recovery hint.
nonisolated enum UserFacingError: LocalizedError, Identifiable, Sendable {
    case noNetwork
    case serverUnreachable
    case authenticationFailed
    case contentUnavailableOffline
    case downloadFailed
    case downloadRemovalFailed
    case playbackFailed
    case syncFailed
    case searchIndexUnavailable
    case unexpected

    var id: String { catalogEntry.identifier }

    var errorDescription: String? {
        Self.localized(catalogEntry.messageKey)
    }

    var recoverySuggestion: String? {
        catalogEntry.recoveryKey.map(Self.localized)
    }

    /// Message and recovery hint as one sentence pair, ready for a toast or an inline label.
    var displayMessage: String {
        var sentences: [String] = []
        if let message = errorDescription { sentences.append(message) }
        if let hint = recoverySuggestion { sentences.append(hint) }
        return sentences.joined(separator: " ")
    }

    static func isCancellation(_ error: any Error) -> Bool {
        switch error {
        case is CancellationError:
            return true
        case let transportError as URLError:
            return transportError.code == .cancelled
        default:
            return false
        }
    }

    static func from(_ error: any Error) -> UserFacingError {
        // A cancelled task is not something to show; callers should drop it where they can,
        // and anything that still reaches this point is reported as `.unexpected`.
        guard !isCancellation(error) else { return .unexpected }
        switch error {
        case let transportError as URLError:
            return category(forTransportCode: transportError.code)
        case let appError as LumaError:
            return category(for: appError)
        default:
            return .unexpected
        }
    }

    // MARK: - Private

    /// Stable identifier plus the catalog keys used for one case.
    private var catalogEntry: (identifier: String, messageKey: String, recoveryKey: String?) {
        switch self {
        case .noNetwork:
            return ("noNetwork", "No internet connection.",
                    "Check your connection and try again.")
        case .serverUnreachable:
            return ("serverUnreachable", "Couldn’t reach your server.",
                    "Make sure the server is running and reachable.")
        case .authenticationFailed:
            return ("authenticationFailed", "Authentication failed.",
                    "Verify your credentials in Settings.")
        case .contentUnavailableOffline:
            return ("contentUnavailableOffline", "This content isn’t available offline.",
                    "Download this content first, or reconnect to your server.")
        case .downloadFailed:
            return ("downloadFailed", "Download failed.",
                    "Check your connection and storage, then try again.")
        case .downloadRemovalFailed:
            return ("downloadRemovalFailed", "Couldn’t remove downloads. Try again.", nil)
        case .playbackFailed:
            return ("playbackFailed", "Couldn’t play this track.",
                    "Try again or skip to another track.")
        case .syncFailed:
            return ("syncFailed", "Couldn’t sync with your server.",
                    "Your changes are saved and will sync when the server is reachable.")
        case .searchIndexUnavailable:
            return ("searchIndexUnavailable", "Couldn’t prepare your music search.",
                    "Reconnect or try rebuilding the search index.")
        case .unexpected:
            return ("unexpected", "Couldn’t complete the action. Try again.", nil)
        }
    }

    private static func category(forTransportCode code: URLError.Code) -> UserFacingError {
        switch code {
        case .notConnectedToInternet, .networkConnectionLost:
            return .noNetwork
        case .userAuthenticationRequired:
            return .authenticationFailed
        default:
            return .serverUnreachable
        }
    }

    private static func category(for appError: LumaError) -> UserFacingError {
        switch appError {
        case .offlineUnavailable:
            return .contentUnavailableOffline
        case .downloadFailed:
            return .downloadFailed
        case .connectionFailed, .serverNotConfigured, .serverNotFound, .credentialsMissing:
            return .serverUnreachable
        default:
            return .unexpected
        }
    }

    private static func localized(_ key: String) -> String {
        String(
            localized: String.LocalizationValue(key),
            bundle: AppUILanguage.localizationBundle,
            locale: AppUILanguage.locale
        )
    }
}
