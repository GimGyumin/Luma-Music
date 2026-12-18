// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

extension JellyfinPlaybackRoute: SettingsChoiceItem {
    var choiceTitle: String {
        switch self {
        case .automatic: String(localized: "Automatic", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case .directPlay: "Direct Play"
        case .universal: "Universal Transcoding"
        case .hls: "HLS"
        case .originalFile: "Original File"
        case .openSubsonic: "OpenSubsonic"
        }
    }

    var choiceSubtitle: String? {
        let key: String.LocalizationValue = switch self {
        case .automatic: "Chooses a server playback method for each track."
        case .directPlay: "Plays the original audio through Jellyfin without conversion."
        case .universal: "Converts music to lossy audio with Jellyfin Universal Audio."
        case .hls: "Converts music to lossy audio and streams it with Jellyfin HLS."
        case .originalFile: "Streams the original Jellyfin file without conversion."
        case .openSubsonic: "Uses the server's OpenSubsonic stream endpoint."
        }
        return String(localized: key, bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }
}

struct ServerPlaybackMethodSelectionView: View {
    @Bindable var settings: StreamingSettings

    var body: some View {
        SettingsChoiceList(
            navigationTitle: "Server Playback Method",
            footer: "Applies to the next server streaming request. Downloaded and cached tracks play locally. Manual Jellyfin methods require server support.",
            note: settings.blocksLossyTranscodingRoutes
                ? "When Wi-Fi or Cellular Streaming is Lossless or Hi-Res Lossless, you can’t choose Universal Transcoding or HLS."
                : nil,
            items: JellyfinPlaybackRoute.allCases,
            selection: Binding(get: { settings.effectiveJellyfinRoute }, set: { settings.jellyfinRoute = $0 }),
            isDisabled: { $0.isLossyTranscoding && settings.blocksLossyTranscodingRoutes }
        )
    }
}
