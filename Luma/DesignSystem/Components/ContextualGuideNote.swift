// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// Apple-style contextual help: a short explanation in the screen where the feature
/// is configured, followed by a link to the full guide. Deliberately lightweight so
/// it does not compete with the primary controls.
struct ContextualGuideNote: View {
    let guide: GuideID
    var title: String? = nil
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let title, !title.isEmpty {
                Text(title)
                    .font(.lumaFootnote.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            Text(message)
                .font(.lumaFootnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            GuideLinkButton(guide: guide)
                .font(.lumaFootnote.weight(.medium))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// "Learn More" that presents a guide. A sheet, because a navigation link in a
/// section footer or card does not reliably respond.
struct GuideLinkButton: View {
    let guide: GuideID
    @State private var isPresented = false

    var body: some View {
        Button(GuideCatalog.languageCode == "ko" ? "더 알아보기" : "Learn More") { isPresented = true }
            .buttonStyle(.borderless)
            .foregroundStyle(LumaColors.controlAccent)
            .accessibilityHint(Text(GuideDefinition(id: guide).title))
            .sheet(isPresented: $isPresented) { GuideSheet(guide: guide) }
    }
}

private struct GuideSheet: View {
    let guide: GuideID
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            GuideView(guide: guide)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        LumaToolbarCloseButton { dismiss() }
                    }
                }
        }
    }
}
