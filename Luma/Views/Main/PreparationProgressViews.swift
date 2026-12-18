// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.

import SwiftUI

/// One line of a preparation pass.
struct PreparationStep: Identifiable, Equatable {
    enum Status: Equatable { case done, active, waiting }
    let title: String
    let status: Status
    var detail: String? = nil
    var id: String { title }

    /// Steps run in order: the first unfinished one is the active one.
    static func sequence(_ steps: [(title: String, done: Bool, detail: String?)]) -> [PreparationStep] {
        var foundActive = false
        return steps.map { step in
            if step.done { return PreparationStep(title: step.title, status: .done) }
            defer { foundActive = true }
            return PreparationStep(title: step.title, status: foundActive ? .waiting : .active,
                                   detail: foundActive ? nil : step.detail)
        }
    }

    /// Whole-pass progress: finished steps plus the active step's own fraction.
    static func overall(_ steps: [PreparationStep], activeFraction: Double?) -> Double {
        guard !steps.isEmpty else { return 0 }
        let done = Double(steps.count { $0.status == .done })
        let partial = steps.contains { $0.status == .active } ? min(max(activeFraction ?? 0, 0), 1) : 0
        return (done + partial) / Double(steps.count)
    }
}

/// The setup-screen layout shared by first-time preparation and library updates.
struct PreparationHeader: View {
    let systemImage: String
    let title: String
    let message: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: systemImage)
                .font(.system(size: 56, weight: .regular))
                .foregroundStyle(Color.lumaAccent)
                .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
                .frame(height: 72)
                .accessibilityHidden(true)
            Text(title)
                .font(.title.bold())
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 440)
    }
}

/// A grouped card: one progress bar, then the steps.
struct PreparationStepsCard: View {
    let steps: [PreparationStep]
    let progress: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ProgressView(value: min(max(progress, 0), 1))
                .tint(Color.lumaAccent)
                .padding(.bottom, 8)
                .animation(.easeInOut(duration: 0.25), value: progress)
            ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                if index > 0 { Divider().padding(.leading, 36) }
                HStack(spacing: 12) {
                    Group {
                        switch step.status {
                        case .done:
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(Color.lumaAccent)
                                .accessibilityLabel(Text("Done"))
                        case .active:
                            ProgressView().controlSize(.small)
                        case .waiting:
                            Image(systemName: "circle")
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                    }
                    .frame(width: 24, height: 24)
                    Text(step.title)
                        .font(.body)
                        .foregroundStyle(step.status == .waiting ? .secondary : .primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if let detail = step.detail {
                        Text(detail)
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: 44)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .frame(maxWidth: 520)
    }
}
