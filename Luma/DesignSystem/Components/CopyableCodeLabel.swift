// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// A small monospaced diagnostic code that copies itself to the clipboard when tapped,
/// briefly turning accent coloured with a checkmark to confirm.
struct CopyableCodeLabel: View {
    let code: String

    /// How long the copied confirmation stays up after the last tap.
    private static let confirmationDuration: Duration = .seconds(1.5)

    @State private var isCopied = false
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        HStack(spacing: LumaSpacing.xs) {
            Text(verbatim: code)
                .font(.caption.monospaced())
                .foregroundStyle(isCopied ? LumaColors.accent : LumaColors.SemanticLabel.tertiary)
            if isCopied {
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(LumaColors.accent)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { copyCode() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabelText)
        .accessibilityHint(String(localized: "Double tap to copy", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { copyCode() }
        .onDisappear {
            resetTask?.cancel()
            resetTask = nil
            isCopied = false
        }
    }

    private var accessibilityLabelText: String {
        String(localized: "Error code \(code)", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }

    // MARK: Actions

    /// Copies the code and (re)starts the confirmation period.
    private func copyCode() {
        PlatformPasteboard.copy(code)
        if !isCopied {
            HapticFeedback.light.trigger()
        }
        withAnimation(.easeInOut(duration: 0.15)) {
            isCopied = true
        }
        resetTask?.cancel()
        resetTask = Task {
            try? await Task.sleep(for: Self.confirmationDuration)
            if Task.isCancelled { return }
            withAnimation(.easeInOut(duration: 0.15)) {
                isCopied = false
            }
        }
    }
}

#Preview {
    VStack(alignment: .leading, spacing: LumaSpacing.m) {
        CopyableCodeLabel(code: "dns-failure")
        CopyableCodeLabel(code: "subsonic-70: Not found")
        CopyableCodeLabel(code: "NSURLErrorDomain -1200")
    }
    .padding()
}
