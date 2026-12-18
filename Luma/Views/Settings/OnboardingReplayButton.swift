// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

struct OnboardingReplayButton: View {
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented = true
        } label: {
            SettingsRowLabel(title: "Review Onboarding", systemImage: "arrow.counterclockwise", color: .blue)
        }
        .sheet(isPresented: $isPresented) {
            NavigationStack {
                OnboardingView(isReplay: true, onReplayComplete: { isPresented = false })
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            LumaToolbarCloseButton { isPresented = false }
                        }
                    }
            }
            .presentationDetents([.large])
        }
    }
}
