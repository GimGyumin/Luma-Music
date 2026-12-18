// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// A menu icon: a system symbol, or one that carries Luma's beamed note, which no system
/// symbol draws.
enum MenuIcon {
    case symbol(String)
    /// The library and suggestions: the note on a stack of records.
    case noteStack
    /// Playlists: the note beside the lines of a list.
    case noteList
}

struct MenuIconView: View {
    let icon: MenuIcon
    /// The height of the drawn icons, following the text size.
    @ScaledMetric private var height = WatchMetrics.menuIconHeight

    var body: some View {
        switch icon {
        case .symbol(let name):
            Image(systemName: name)
        // Shapes pick up a material's vibrancy, which leaves them greyer than the symbols.
        case .noteStack:
            stack.foregroundStyle(.white)
        case .noteList:
            list.foregroundStyle(.white)
        }
    }

    private var stack: some View {
        VStack(spacing: height * 0.08) {
            Capsule().frame(width: height * 0.6, height: height * 0.09)
            Capsule().frame(width: height * 0.8, height: height * 0.09)
            RecordWithNote()
                .frame(width: height, height: height * 0.66)
        }
    }

    private var list: some View {
        HStack(alignment: .center, spacing: height * 0.08) {
            VStack(alignment: .leading, spacing: height * 0.18) {
                ForEach([0.55, 0.55, 0.3], id: \.self) { width in
                    Capsule().frame(width: height * width, height: height * 0.1)
                }
            }
            .frame(width: height * 0.55, alignment: .leading)
            BeamedNoteShape()
                .frame(width: height * 0.55, height: height * 0.74)
        }
    }
}

/// A record sleeve with the note cut out of it. The note is removed from the shape itself, since
/// blending it out drops the whole sleeve over a sheet's material.
private struct RecordWithNote: Shape {
    func path(in rect: CGRect) -> Path {
        let note = CGRect(x: rect.midX - rect.width * 0.17, y: rect.midY - rect.height * 0.34,
                          width: rect.width * 0.34, height: rect.height * 0.68)
        return Path(roundedRect: rect, cornerRadius: rect.height * 0.27)
            .subtracting(BeamedNoteShape().path(in: note))
    }
}
