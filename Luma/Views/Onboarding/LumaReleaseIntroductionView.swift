// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

struct LumaReleaseIntroductionView: View {
    let isUpdate: Bool
    let onContinue: () -> Void

    private func text(_ key: String.LocalizationValue) -> String {
        String(localized: key, bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }

    var body: some View {
        splash
            .interactiveDismissDisabled()
            .presentationDragIndicator(.hidden)
    }

    private var splash: some View {
        LumaSplashView(
            title: isUpdate ? text("What’s New in Luma") : text("Get Started with Luma"),
            summary: text("Your music, beautifully in tune."),
            icon: "music.note", accent: LumaColors.accent, appIconName: "WelcomeAppIcon",
            appIconSize: 58,
            features: [
                .init(icon: "play.rectangle", title: text("A closer look at your music"),
                      detail: text("Explore albums and rediscover favorites with artwork that takes center stage.")),
                .init(icon: "quote.bubble", title: text("Follow every word"),
                      detail: text("Read along with lyrics, translations, and pronunciation when available.")),
                .init(icon: "slider.horizontal.3", title: text("Make yourself at home"),
                      detail: text("Choose your audio quality and manage downloaded music in Storage."))
            ],
            footnote: nil,
            buttonTitle: text("Continue"),
            buttonIdentifier: "luma.introduction.continue", onContinue: onContinue
        )
    }
}
