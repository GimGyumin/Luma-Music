// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// First onboarding step: pick the app UI language.
struct OnboardingLanguageStepView: View {
    let onContinue: () -> Void

    @State private var selection = AppUILanguage.preferredForPicker
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Form {
            Section {
                SetupHeader(icon: "globe", title: String(localized: "Choose Your Language", bundle: AppUILanguage.localizationBundle(for: localeForSelection), locale: localeForSelection),
                            subtitle: String(localized: "You can change this later in Settings.", bundle: AppUILanguage.localizationBundle(for: localeForSelection), locale: localeForSelection))
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 20, leading: 20, bottom: 8, trailing: 20))

            Section {
                // Native inline picker: the system draws the checkmark and
                // VoiceOver selection state.
                Picker(selection: $selection.animation(reduceMotion ? nil : .easeInOut(duration: 0.2))) {
                    ForEach(AppUILanguage.allCases) { language in
                        Text(language.displayName).tag(language)
                    }
                } label: {
                    EmptyView()
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text(String(localized: "Language", bundle: AppUILanguage.localizationBundle(for: localeForSelection), locale: localeForSelection))
            }
        }
        .modifier(SetupFormStyle())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button {
                AppUILanguage.select(selection)
                onContinue()
            } label: {
                Text(String(localized: "Continue", bundle: AppUILanguage.localizationBundle(for: localeForSelection), locale: localeForSelection))
            }
            .buttonStyle(SetupPrimaryButtonStyle(isCapsule: true))
            .accessibilityIdentifier("onboarding.language.continue")
            .padding(.horizontal, 28)
            .padding(.top, 12)
            .padding(.bottom, 24)
            .frame(maxWidth: 500)
            .frame(maxWidth: .infinity)
            .background { SetupBackground() }
        }
        .environment(\.locale, localeForSelection)
    }

    private var localeForSelection: Locale {
        Locale(identifier: selection.rawValue)
    }
}
