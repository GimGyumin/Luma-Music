// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

struct SetupBackground: View {
    var body: some View {
        Color(uiColor: .systemBackground).ignoresSafeArea()
    }
}

struct SetupHeader: View {
    let icon: String
    let title: String
    let subtitle: String

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: icon)
                .symbolRenderingMode(.monochrome)
                .font(.system(size: 54, weight: .regular))
                .foregroundStyle(LumaColors.accent)
                .frame(height: 68)
                .accessibilityHidden(true)
            Text(title)
                .font(.largeTitle.bold())
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .font(.body)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(.top, 28)
        .padding(.bottom, 24)
    }
}

// Onboarding uses the system navigation back button. Steps that need to step
// back inside one screen put a standard Back item in the system toolbar; no
// hand-drawn glass back buttons (see docs/NATIVE_UI_GUIDELINES.md).

/// Full-width primary action (Continue, Sign In, Retry).
///
/// A `PrimitiveButtonStyle` that re-creates a real `Button` with the system
/// prominent style, so iOS draws the fill, Liquid Glass (iOS 26), pressed,
/// disabled and focus states. This style only widens the label and keeps the
/// semibold title used by the setup screens.
struct SetupPrimaryButtonStyle: PrimitiveButtonStyle {
    var accent: Color = LumaColors.accent
    /// Capsule for a page's single closing action; the automatic shape elsewhere.
    var isCapsule = false

    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role, action: configuration.trigger) {
            configuration.label
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity)
        }
        .modifier(SetupProminentStyle())
        .controlSize(.large)
        .tint(accent)
        .buttonBorderShape(isCapsule ? .capsule : .automatic)
    }
}

private struct SetupProminentStyle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.buttonStyle(.glassProminent)
        } else {
            content.buttonStyle(.borderedProminent)
        }
    }
}

struct SetupFormStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
            .background { SetupBackground() }
            .tint(LumaColors.controlAccent)
            .listSectionSpacing(18)
            .navigationBarTitleDisplayMode(.inline)
            .navigationTitle("")
    }
}

struct OnboardingStepView<Content: View>: View {
    let icon: String
    let title: String
    let subtitle: String
    let stepIndex: Int
    let totalSteps: Int
    let onSkip: () -> Void
    let onContinue: () -> Void
    var skipTitle: String? = nil
    /// Off for a step that is not part of a numbered sequence.
    var showsStepCount = true
    @ViewBuilder let content: () -> Content

    var body: some View {
        Form {
            Section {
                SetupHeader(icon: icon, title: title, subtitle: subtitle)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 8, trailing: 20))
            content()
        }
        .modifier(SetupFormStyle())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 12) {
                if showsStepCount {
                    Text(String(localized: "Step \(stepIndex + 1) of \(totalSteps)", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Button(String(localized: "Continue", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), action: onContinue)
                    .buttonStyle(SetupPrimaryButtonStyle())
                    .accessibilityIdentifier("onboarding.step.continue")
                Button(skipTitle ?? String(localized: "Set Up Later", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), action: onSkip)
                    .accessibilityIdentifier("onboarding.step.skip")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 36)
                    .buttonStyle(.plain)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
            .background { SetupBackground() }
        }
    }
}
