// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// The wide Play capsule in album and playlist headers.
struct PlayButton: View {
    let action: () -> Void
    var label: String = "Play"
    var isDisabled: Bool = false
    var accentColor: Color = LumaColors.accent
    /// A fixed height for headers that line several capsules up; nil sizes the capsule to its label.
    var height: CGFloat? = nil
    /// Artwork headers pass a color derived from the cover, because the capsule is black or white there.
    var labelColor: Color = .lumaAccentText

    private var capsuleFill: Color { isDisabled ? accentColor.opacity(0.45) : accentColor }

    var body: some View {
        Button(action: play) {
            Label(label, systemImage: "play.fill")
                .font(.lumaCellTitle)
                .foregroundStyle(labelColor)
                .padding(.vertical, height == nil ? LumaSpacing.m : 0)
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .background(capsuleFill, in: Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
    }

    private func play() {
        HapticFeedback.medium.trigger()
        action()
    }
}

#Preview {
    VStack(spacing: LumaSpacing.l) {
        PlayButton(action: {})
        PlayButton(action: {}, label: "Shuffle", isDisabled: true)
    }
    .padding()
}
