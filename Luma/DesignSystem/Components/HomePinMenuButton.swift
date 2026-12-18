// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// "Pin to Home" or "Unpin from Home", whichever applies. When the list is full it sets
/// `limitAlertShown`; pair it with `homePinLimitAlert`.
struct HomePinMenuButton: View {
    let pin: HomePin
    @Binding var limitAlertShown: Bool
    /// Playlists name the item in the label instead of the place.
    var pinLabel = String(localized: "Pin to Home", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    var unpinLabel = String(localized: "Unpin from Home", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)

    @Environment(\.appContainer) private var container

    var body: some View {
        PinMembershipReader(itemType: pin.kind, itemId: pin.id) { pinned in
            Button {
                if pinned {
                    container?.unpinFromHome(pin.kind, id: pin.id)
                } else if container?.pinToHome(pin) == .listFull {
                    limitAlertShown = true
                }
            } label: {
                Label(pinned ? unpinLabel : pinLabel, systemImage: pinned ? "pin.slash" : "pin")
            }
        }
    }
}

extension View {
    /// Explains that nothing more fits in the pinned items on Home.
    func homePinLimitAlert(isPresented: Binding<Bool>) -> some View {
        alert(String(localized: "Pin Limit Reached", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
              isPresented: isPresented) {
            Button(String(localized: "OK", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)) {}
        } message: {
            Text(PinError.limitReached.errorDescription ?? "")
        }
    }
}
