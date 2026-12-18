// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Top-level sections reachable from the iPadOS menu bar's View menu.
///
/// HIG (The menu bar, iPadOS): apps with tab navigation should list each tab in the View menu
/// and give it a key binding. `MainTabView` maps these onto its own tab values.
nonisolated enum LumaMainSection: String, CaseIterable, Sendable {
    case home, discover, radio, library, search

    static let notificationKey = "section"
}

extension Notification.Name {
    nonisolated static let lumaSelectMainSection = Notification.Name(rawValue: "luma.selectMainSection")
}

/// iPadOS menu bar and hardware-keyboard commands (Playback menu + View menu sections).
///
/// Every command is also reachable from the app's own UI, as the HIG requires, because the
/// menu bar stays hidden until the pointer or a swipe reveals it. Shortcuts avoid the standard
/// ones the HIG reserves (Command-Left/Right arrow change the keyboard layout, Command-S, -P…).
struct LumaCommands: Commands {
    let container: AppContainer?

    private var playerState: PlayerState? { container?.playerState }
    private var hasTrack: Bool { playerState?.currentTrack != nil }
    private var isPlaying: Bool { playerState?.playbackState == .playing }

    var body: some Commands {
        CommandMenu(Self.text("Playback")) {
            Button(isPlaying ? Self.text("Pause") : Self.text("Play")) {
                perform { await $0.togglePlayPause() }
            }
            .keyboardShortcut(.space, modifiers: [])
            .disabled(!hasTrack)

            Button(Self.text("Next Track")) {
                perform { try? await $0.skipToNext() }
            }
            .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            .disabled(!hasTrack)

            Button(Self.text("Previous Track")) {
                perform { try? await $0.skipToPrevious() }
            }
            .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            .disabled(!hasTrack)

            Divider()

            Toggle(Self.text("Shuffle"), isOn: shuffleBinding)
                .disabled(!hasTrack)

            Picker(Self.text("Repeat"), selection: repeatBinding) {
                Text(Self.text("Repeat Off")).tag(RepeatMode.off)
                Text(Self.text("Repeat All")).tag(RepeatMode.all)
                Text(Self.text("Repeat One")).tag(RepeatMode.one)
            }
            .disabled(!hasTrack)

            Divider()

            Button(Self.text("Now Playing")) {
                NotificationCenter.default.post(name: .lumaOpenFullPlayer, object: nil)
            }
            .disabled(!hasTrack)

            Button(Self.text("Lyrics")) {
                NotificationCenter.default.post(name: .lumaOpenFullPlayerLyrics, object: nil)
            }
            .disabled(!hasTrack)
        }

        CommandGroup(before: .sidebar) {
            ForEach(Array(LumaMainSection.allCases.enumerated()), id: \.element) { index, section in
                Button(Self.title(for: section)) {
                    NotificationCenter.default.post(
                        name: .lumaSelectMainSection, object: nil,
                        userInfo: [LumaMainSection.notificationKey: section.rawValue])
                }
                .keyboardShortcut(Self.shortcut(for: section, index: index))
                .disabled(container == nil)
            }
            Divider()
        }
    }

    private var shuffleBinding: Binding<Bool> {
        Binding(
            get: { playerState?.isShuffled ?? false },
            set: { newValue in
                guard newValue != playerState?.isShuffled else { return }
                perform { await $0.toggleShuffle() }
            })
    }

    private var repeatBinding: Binding<RepeatMode> {
        Binding(
            get: { playerState?.repeatMode ?? .off },
            set: { mode in perform { await $0.setRepeatMode(mode) } })
    }

    private func perform(_ action: @escaping @MainActor (any PlayerServiceProtocol) async -> Void) {
        guard let service = container?.playerService else { return }
        Task { await action(service) }
    }

    private static func shortcut(for section: LumaMainSection, index: Int) -> KeyboardShortcut {
        // Command-F is the standard Find shortcut, which is what the Search tab does.
        if section == .search { return KeyboardShortcut("f", modifiers: .command) }
        return KeyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
    }

    private static func title(for section: LumaMainSection) -> String {
        switch section {
        case .home: text("Home")
        case .discover: text("New Music")
        case .radio: text("Radio")
        case .library: text("Library")
        case .search: text("Search")
        }
    }

    /// Menu titles follow the in-app language, like the tab titles in `MainTabView`.
    private static func text(_ key: String.LocalizationValue) -> String {
        String(localized: key, bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }
}
