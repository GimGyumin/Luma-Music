// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import SwiftUI
import UIKit

/// The title and explanation of an unavailable screen, without a symbol. Offline, a
/// Settings link follows, as in Music.
/// Shared by the offline Home screen and every page that fails to load.
struct LumaUnavailableText: View {
    let copy: LoadFailureCopy
    var retry: (() async -> Void)? = nil

    var body: some View {
        VStack(spacing: LumaSpacing.l) {
            VStack(spacing: 4) {
                Text(copy.title)
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(copy.message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityActions {
                if let retry {
                    Button(String(localized: "Retry", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)) {
                        Task { await retry() }
                    }
                }
            }
            if copy.offersSettings {
                Button(String(localized: "Settings", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)) {
                    LumaSystemSettings.openAppSettings()
                }
                .font(.subheadline)
                .buttonStyle(.borderless)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 325)
        .padding(.horizontal, 24)
    }
}

/// What to say when something could not load. A connection failure reads the
/// same everywhere as it does on Home.
nonisolated struct LoadFailureCopy: Equatable {
    let title: String
    let message: String
    /// The device itself has no connection, which is fixed in Settings.
    var offersSettings = false

    @MainActor
    static func resolve(error: UserFacingError?, isOnline: Bool, isServerReachable: Bool,
                        title: String, message: String?) -> LoadFailureCopy {
        if !isOnline || error == .noNetwork { return .offline }
        if !isServerReachable || error == .serverUnreachable { return .serverUnreachable }
        return LoadFailureCopy(title: title, message: message ?? error?.displayMessage ?? "")
    }

    @MainActor
    static var offline: LoadFailureCopy {
        let title = String(localized: "No Internet Connection", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        if UIDevice.current.userInterfaceIdiom == .phone {
            return LoadFailureCopy(title: title, message: String(
                localized: "Your iPhone is not connected to the internet. To connect, turn off Airplane Mode or join a Wi-Fi network.",
                bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), offersSettings: true)
        }
        return LoadFailureCopy(title: title, message: String(
            localized: "This device is not connected to the internet. To connect, join a Wi-Fi network.",
            bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), offersSettings: true)
    }

    @MainActor
    static var serverUnreachable: LoadFailureCopy {
        LoadFailureCopy(
            title: String(localized: "Cannot Reach Server", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
            message: String(localized: "Luma can't reach your music server. Check your network connection and that the server is running.",
                            bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
    }
}

/// A page, or a section of one, that could not load.
///
/// There is no Retry button. Loading runs again when the connection returns, on
/// pull to refresh, and from VoiceOver's actions.
struct LoadFailureView: View {
    let title: String
    var message: String? = nil
    var error: UserFacingError? = nil
    /// A page fills the screen and can be pulled. A section sits inside a
    /// scrolling page that already can.
    var isPage = true
    var retry: (() async -> Void)? = nil

    @Environment(\.appContainer) private var container

    private var isOnline: Bool { container?.serverState.isOnline ?? true }
    private var isServerReachable: Bool { container?.serverState.isServerReachable ?? true }

    var body: some View {
        let copy = LoadFailureCopy.resolve(error: error, isOnline: isOnline, isServerReachable: isServerReachable,
                                           title: title, message: message)
        let text = LumaUnavailableText(copy: copy, retry: retry)
        Group {
            if !isPage {
                text.frame(maxWidth: .infinity).padding(.vertical, 64)
            } else if let retry {
                GeometryReader { proxy in
                    ScrollView {
                        text.frame(width: proxy.size.width)
                            .frame(minHeight: proxy.size.height)
                    }
                    // Its own task: a retry that succeeds removes this view, which
                    // cancels the refresh action but must not cancel the load.
                    .refreshable { await Task { await retry() }.value }
                }
            } else {
                text.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onChange(of: isOnline && isServerReachable) { _, connected in
            guard connected, let retry else { return }
            Task { await retry() }
        }
    }
}
