// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.

import SwiftUI

/// The completion screen follows the system setup handoff: one status symbol,
/// a short title, a single sentence, and a plain footnote above the CTA.
struct OnboardingWelcomeView: View {
    let onComplete: () -> Void
    var showsBackgroundWorkNote = true
    @Environment(\.locale) private var locale

    private func text(_ key: String.LocalizationValue) -> String {
        String(localized: key, bundle: AppUILanguage.localizationBundle(for: locale), locale: locale)
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: 40)

                    AnimatedSetupCheckmark()
                        .frame(width: 76, height: 76)
                        .accessibilityHidden(true)

                    Text(text("You’re All Set"))
                        .font(.largeTitle.bold())
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, 24)

                    Text(text("You can now enjoy your music in Luma Music."))
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.top, 10)

                    Spacer(minLength: 40)

                    if showsBackgroundWorkNote {
                        Text(text("Library indexing and background tasks will continue. During this time, battery usage may temporarily increase, and your device may feel warm. You can check the progress in the Profile tab."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.bottom, 16)
                    }

                    Button(text("Get Started"), action: onComplete)
                        .buttonStyle(SetupPrimaryButtonStyle(isCapsule: true))
                        .accessibilityIdentifier("onboarding.welcome.start")
                }
                .padding(.horizontal, 28)
                .padding(.top, 24)
                .padding(.bottom, 28)
                .frame(minHeight: geometry.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
        }
        .background(PlatformColors.systemBackground.ignoresSafeArea())
    }
}

/// The completion mark draws itself: the ring sweeps closed, then the check is
/// stroked in with a success haptic. Reduce Motion shows the finished mark.
private struct AnimatedSetupCheckmark: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var ring: CGFloat = 0
    @State private var check: CGFloat = 0
    @State private var scale: CGFloat = 0.86

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let line = side * 0.075
            ZStack {
                Circle()
                    .trim(from: 0, to: ring)
                    .stroke(LumaColors.accent, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                SetupCheckmarkShape()
                    .trim(from: 0, to: check)
                    .stroke(LumaColors.accent, style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
                    .padding(side * 0.27)
            }
            .padding(line / 2)
            .scaleEffect(scale)
        }
        .onAppear(perform: play)
    }

    private func play() {
        guard !reduceMotion else {
            ring = 1; check = 1; scale = 1
            return
        }
        withAnimation(.easeInOut(duration: 0.55)) { ring = 1 }
        withAnimation(.spring(response: 0.45, dampingFraction: 0.62).delay(0.2)) { scale = 1 }
        withAnimation(.easeOut(duration: 0.35).delay(0.45)) { check = 1 }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            HapticFeedback.success.trigger()
        }
    }
}

/// A checkmark in a unit square, drawn from its short stroke to its long one.
private struct SetupCheckmarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY + rect.height * 0.04))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.maxY - rect.height * 0.12))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.1))
        return path
    }
}
