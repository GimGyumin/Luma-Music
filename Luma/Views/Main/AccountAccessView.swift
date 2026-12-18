// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

struct AccountAccessView: View {
    let isSigningOut: Bool
    let onSignIn: () -> Void

    var body: some View {
        VStack(spacing: LumaSpacing.m) {
            if isSigningOut {
                ProgressView(text("Signing Out…"))
            } else {
                Text(text("Sign In Required"))
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("luma.account.sign-in-required")
                Text(text("Sign in to your music server to use Luma."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button(text("Sign In"), action: onSignIn)
                    .lumaGlassAction(prominent: true)
                    .accessibilityIdentifier("luma.account.sign-in")
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 325)
        .padding(.horizontal, LumaSpacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { PlatformColors.systemBackground.ignoresSafeArea() }
    }

    private func text(_ key: String.LocalizationValue) -> String {
        String(localized: key, bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }
}

struct LibraryAccountSyncCard: View {
    enum Status: Equatable {
        case syncing
        case failed
    }

    @Environment(\.appContainer) private var container
    let status: Status
    let onRetry: () -> Void

    var body: some View {
        VStack(spacing: LumaSpacing.m) {
            switch status {
            case .syncing:
                let progress = container?.libraryIndexService.progress ?? 0
                Text(text("Syncing your library"))
                    .font(.subheadline.weight(.medium))
                ProgressView(value: progress > 0 ? progress : nil)
                    .progressViewStyle(.linear)
                    .accessibilityLabel(text("Syncing your library"))
            case .failed:
                Text(text("Library update failed"))
                    .font(.subheadline.weight(.medium))
                Button(text("Try Again"), action: onRetry)
                    .buttonStyle(.bordered)
                    .tint(.secondary)
                    .foregroundStyle(.primary)
            }
        }
        .multilineTextAlignment(.center)
        .padding(LumaSpacing.l)
        .frame(maxWidth: .infinity)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))
        .accessibilityIdentifier("luma.library.account-sync")
    }

    private func text(_ key: String.LocalizationValue) -> String {
        String(localized: key, bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }
}

struct LibraryAccountLoadingView: View {
    @Environment(\.appContainer) private var container
    let status: LibraryAccountSyncCard.Status
    let onRetry: () -> Void

    var body: some View {
        Group {
            if status == .syncing {
                let progress = container?.libraryIndexService.progress ?? 0
                VStack(spacing: LumaSpacing.m) {
                    Image(systemName: "music.note.list")
                        .font(.system(size: 36, weight: .medium))
                        .foregroundStyle(LumaColors.accent)
                        .frame(width: 72, height: 72)
                        .background(LumaColors.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 22))
                        .accessibilityHidden(true)
                    Text("Loading Library…")
                        .font(.title3.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text("Your music will appear when your library finishes loading.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    ProgressView(value: progress > 0 ? progress : nil)
                        .progressViewStyle(.linear)
                        .accessibilityLabel(Text("Loading Library…"))
                }
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("luma.library.loading")
            } else {
                LibraryAccountSyncCard(status: status, onRetry: onRetry)
            }
        }
        .frame(maxWidth: 380)
        .padding(LumaSpacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
