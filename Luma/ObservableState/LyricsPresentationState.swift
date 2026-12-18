// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// Presentation-only lyric layer visibility that outlives a single
/// `FullPlayerView` instance.
///
/// `LyricsViewModel` is created when the full player appears and discarded when
/// it is dismissed. Translation and pronunciation visibility are user choices,
/// not song metadata, so closing the player must not silently reset them.
/// This state is process-scoped: it does not override the user's persisted
/// translation settings or per-song lyrics data.
@MainActor
final class LyricsPresentationState {
    private var translationsVisible: Bool?
    private var pronunciationsVisible: Bool?
    private var serverSelection: (serverID: UUID, songID: String, language: String?)?

    func capture(from model: LyricsViewModel) {
        if let choice = model.translationVisibilityPreference ?? (model.isShowingTranslation ? true : nil) {
            translationsVisible = choice
        }
        // Only an explicit user choice is carried over. A reading that appeared on
        // its own must not turn pronunciation on for every later lyrics screen.
        if let choice = model.pronunciationVisibilityPreference {
            pronunciationsVisible = choice
        }
        if model.hasExplicitServerTranslationSelection {
            serverSelection = (model.serverId, model.songId, model.selectedServerTranslationLang)
        }
    }

    func prepare(_ model: LyricsViewModel) {
        model.translationVisibilityPreference = translationsVisible
        model.pronunciationVisibilityPreference = pronunciationsVisible
        if let serverSelection, serverSelection.serverID == model.serverId, serverSelection.songID == model.songId {
            model.hasExplicitServerTranslationSelection = true
            model.selectedServerTranslationLang = serverSelection.language
        }
    }
}
