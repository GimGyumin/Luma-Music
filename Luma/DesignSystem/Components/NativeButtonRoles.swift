// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

extension ButtonRole {
    /// iOS 26 adds explicit confirmation and close semantics to `ButtonRole`.
    /// The project still deploys to iOS 18.6, where those roles do not exist.
    /// Returning `nil` keeps the pre-26 button visually and behaviourally unchanged
    /// while allowing every call site to use one native `Button` initializer.
    nonisolated static var lumaConfirm: ButtonRole? {
        if #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *) {
            return .confirm
        }
        return nil
    }
}

// MARK: - Native toolbar actions
//
// These wrappers only choose between the iOS 26 default-label initializer and
// the pre-26 text button. They draw nothing themselves.
//
// Rules (docs/NATIVE_UI_GUIDELINES.md):
// - Use them ONLY inside a `ToolbarItem`. `Button(role:action:)` draws the X /
//   checkmark glyph in a toolbar; in ordinary content it shows its default
//   *text* label ("Close", "Done"), which is the old-style text button.
// - Close and Cancel go in `.cancellationAction` (leading edge on iOS).
//   Confirm goes in `.confirmationAction` (trailing edge, accent-prominent).
//   Never put a close X in `.confirmationAction`: it would appear on the right
//   with the prominent accent treatment.

/// Toolbar close button. iOS 26 supplies the system X label and Liquid Glass
/// treatment; older systems use the standard localized "Close" text action.
struct LumaToolbarCloseButton: View {
    let action: () -> Void

    var body: some View {
        if #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *) {
            Button(role: .close, action: action)
        } else {
            Button("Close", action: action)
        }
    }
}

/// Toolbar cancel button for edits that may be discarded.
struct LumaToolbarCancelButton: View {
    let action: () -> Void

    var body: some View {
        if #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *) {
            Button(role: .cancel, action: action)
        } else {
            Button("Cancel", role: .cancel, action: action)
        }
    }
}

/// Toolbar confirmation button. iOS 26 supplies the system checkmark and
/// Liquid Glass treatment; older systems use the localized text title.
struct LumaToolbarConfirmButton: View {
    var title: LocalizedStringKey = "Done"
    var isEnabled: Bool = true
    let action: () -> Void

    var body: some View {
        if #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *) {
            Button(role: .confirm, action: action)
                .disabled(!isEnabled)
        } else {
            Button(title, action: action)
                .disabled(!isEnabled)
        }
    }
}
