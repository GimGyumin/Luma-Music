// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// Quick Connect signs in without a password, but Subsonic metadata, sharing
/// and playback still need one. Verification opens the same password sign-in
/// shown when Keychain lost the password, so both paths save it identically.
struct AccountVerificationRow: View {
    @Binding var isPresentingSignIn: Bool

    var body: some View {
        Button {
            isPresentingSignIn = true
        } label: {
            HStack {
                Text("Account Verification Required")
                    .foregroundStyle(.primary)
                Spacer()
                Text("1").font(.caption.weight(.semibold)).foregroundStyle(.white)
                    .padding(6).background(.red, in: Circle())
                    .accessibilityLabel(Text("One account action required"))
            }
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("luma.account.verification")
    }
}

/// Owned by the list, not the row: the row disappears as soon as the password
/// is saved, and the sheet must outlive it to dismiss normally.
struct AccountVerificationSignInSheet: ViewModifier {
    @Binding var isPresented: Bool
    @Environment(\.appContainer) private var container

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented) {
            if let container, let server = container.serverState.activeServer {
                ServerPasswordSignInSheet(
                    server: server,
                    serverService: container.serverService,
                    onFinish: { isPresented = false }
                )
            }
        }
    }
}
