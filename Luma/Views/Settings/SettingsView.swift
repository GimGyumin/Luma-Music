// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Music preferences use plain grouped rows, with explanations outside the cards.
struct SettingsView: View {
    @Environment(\.appContainer) private var container
    @ObservedObject private var appleMusic = AppleMusicSettings.shared
    @AppStorage("luma.history.enabled") private var listeningHistoryEnabled = true
    @AppStorage("luma.visuals.albumFollowsAppearance") private var albumFollowsAppearance = false
    @AppStorage(ImmersiveArtworkSettings.forceKey) private var forceImmersiveAlbums = false
    @AppStorage(MotionArtworkSelection.autoplayKey) private var motionArtworkAutoplay = true
    @AppStorage(AppleArtworkNetworkAccess.lookupKey) private var appleArtworkLookup = AppleArtworkNetworkAccess.lookupByDefault
    @AppStorage(AppleArtworkNetworkAccess.cellularMotionKey) private var artworkOnCellular = false
    @AppStorage(AppleArtworkNetworkAccess.lockScreenMotionKey) private var lockScreenMotion = AppleArtworkNetworkAccess.lockScreenDefault
    @AppStorage(LocalizedTitles.settingKey) private var localizedTitles = true
    @State private var confirmsAppleCacheClear = false
    @State private var clearingAppleCache = false
    @AppStorage("luma.visuals.animatedArtwork") private var animatedArtwork = true
    @AppStorage(LumaFlowSettings.bassResponseKey) private var bassResponse = true
    @AppStorage("luma.download.automaticAfterStreaming") private var automaticDownloadsEnabled = false
    @AppStorage("luma.download.automaticOverCellular") private var automaticDownloadsOverCellular = false

    var body: some View {
        // Account and Server live on the account sheet that opens this screen.
        Form {
            audioSection
            downloadsSection
            displaySections
            appleMusicSection
            librarySection
            if #available(iOS 27.0, macOS 27.0, *) {
                NativeSearchSettingsSection()
            }
            appSection
        }
        .formStyle(.grouped)
        .modifier(SettingsSubpageStyle())
        .lumaContentWidth(.readable)
        .navigationTitle(Text("Music"))
        .alert("Clear Apple Music Cache?", isPresented: $confirmsAppleCacheClear) {
            Button("Cancel", role: .cancel) {}
            Button("Clear Apple Music Cache", role: .destructive) {
                Task {
                    clearingAppleCache = true
                    await AppleMusicArtworkProvider.clearArtworkCaches()
                    await container?.nowPlayingService.refreshArtworkPresentation()
                    clearingAppleCache = false
                }
            }
        }
    }

    private var librarySection: some View {
        Section {
            Toggle(isOn: $appleMusic.enrichMetadata) {
                SettingsRowTitle("Enrich Album & Artist Info", icon: .init("text.book.closed.fill", .orange))
            }
            Toggle(isOn: $listeningHistoryEnabled) {
                SettingsRowTitle("Use Listening History", icon: .init("clock.arrow.circlepath", .blue))
            }
        } header: {
            SettingsSectionHeader("Library")
        } footer: {
            VStack(alignment: .leading, spacing: LumaSpacing.s) {
                SettingsSectionFooter("Fills missing album and artist descriptions from external sources.")
                SettingsSectionFooter("Listening activity on this device is used for Recently Played and Listening Replay.")
            }
        }
    }

    private var audioSection: some View {
        Section {
            if let settings = container?.streamingSettings {
                SettingsNavigationRow("Dolby Atmos", value: settings.dolbyAtmosMode.choiceTitle, icon: .init("hifispeaker.fill", .indigo)) {
                    DolbyAtmosSettingsView(settings: settings)
                }
                SettingsNavigationRow("Audio Quality", icon: .init("waveform", .pink)) {
                    AudioQualitySettingsView(settings: settings)
                }
            }
            SettingsNavigationRow("Song Transitions", value: transitionValue, icon: .init("arrow.triangle.swap", .orange)) { PlaybackSettingsView() }
            if let replayGain = container?.replayGainSettings {
                Toggle(isOn: Binding(
                    get: { replayGain.enabled },
                    set: {
                        replayGain.enabled = $0
                        Task { await container?.playerService.replayGainSettingsDidChange() }
                    }
                )) {
                    SettingsRowTitle("Volume Leveling", icon: .init("speaker.wave.2.fill", .blue))
                }
                if replayGain.enabled {
                    SettingsNavigationRow("Volume Leveling Options", icon: .init("slider.horizontal.3", .gray)) { ReplayGainDetailSettingsView() }
                }
            }
        } header: {
            SettingsSectionHeader("Audio")
        }
    }

    private var downloadsSection: some View {
        Section {
            if let settings = container?.streamingSettings {
                SettingsNavigationRow("Download Quality", value: settings.effectiveDownloadFormat.title, icon: .init("arrow.down.circle.fill", .blue)) {
                    DownloadQualitySettingsView(settings: settings)
                }
                Toggle(isOn: Binding(
                    get: { settings.preferDolbyAtmosDownload },
                    set: { settings.preferDolbyAtmosDownload = $0 }
                )) {
                    SettingsRowTitle("Download Dolby Atmos Version", icon: .init("hifispeaker.fill", .indigo))
                }
            }
            Toggle(isOn: $automaticDownloadsEnabled) {
                SettingsRowTitle("Automatic Downloads", icon: .init("arrow.down.app.fill", .green))
            }
            if automaticDownloadsEnabled {
                Toggle(isOn: $automaticDownloadsOverCellular) {
                    SettingsRowTitle("Automatic Downloads over Cellular", icon: .init("antenna.radiowaves.left.and.right", .green))
                }
            }
            SettingsNavigationRow("Storage", icon: .init("internaldrive.fill", .gray)) { StorageManagementView() }
        } header: {
            SettingsSectionHeader("Downloads")
        } footer: {
            VStack(alignment: .leading, spacing: LumaSpacing.s) {
                SettingsSectionFooter("Automatically saves songs after playback begins. Automatic streaming cache also turns off when this is off. Cellular downloads use mobile data and can be turned off separately.")
                SettingsSectionFooter("Dolby Atmos downloads in Now Playing and Automatic Downloads preserve the original spatial file when a matching version is available. Otherwise, your download quality applies. Existing downloads are unchanged.")
                ContextualGuideNote(
                    guide: .offlineDownloads,
                    message: String(localized: "Downloads are saved until you remove them. The streaming cache is temporary and can be cleared without deleting downloads or playlists.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                )
            }
        }
    }

    private var displaySections: some View {
        Section {
            SettingsNavigationRow("Lyrics & Translation", icon: .init("quote.bubble.fill", .pink)) { LyricsSettingsView() }
            Toggle(isOn: $animatedArtwork) {
                SettingsRowTitle("Animated Background", icon: .init("sparkles", .purple))
            }
            Toggle(isOn: $bassResponse) {
                SettingsRowTitle("Bass Response", icon: .init("waveform.path", .orange))
            }
            .disabled(!animatedArtwork)
            Toggle(isOn: $albumFollowsAppearance) {
                SettingsRowTitle("Match Album Background to Appearance", icon: .init("circle.lefthalf.filled", .gray))
            }
            Toggle(isOn: $forceImmersiveAlbums) {
                SettingsRowTitle("Force Immersive View", icon: .init("arrow.up.left.and.arrow.down.right", .indigo))
            }
        } header: {
            SettingsSectionHeader("Display & Lyrics")
        } footer: {
            VStack(alignment: .leading, spacing: LumaSpacing.s) {
                SettingsSectionFooter("The background moves with the music while Now Playing is visible.")
                SettingsSectionFooter("The background reacts gently to the bass in the song. It turns off in Low Power Mode and when Reduce Motion is on.")
                SettingsSectionFooter("Apply the immersive layout even to albums without dedicated immersive artwork.")
                ContextualGuideNote(
                    guide: .immersiveArtwork,
                    message: String(localized: "Immersive artwork needs a cover that the server can load at a sufficient resolution and whose edges extend naturally.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                )
            }
        }
    }

    private var appleMusicSection: some View {
        Section {
            Toggle(isOn: $appleArtworkLookup) {
                SettingsRowTitle("Look Up Apple Music Artwork and Metadata", icon: .init("magnifyingglass", .pink))
            }
            Toggle(isOn: $localizedTitles) {
                SettingsRowTitle("Show Titles in App Language", icon: .init("character.bubble.fill", .teal))
            }
            .disabled(!appleArtworkLookup)
            Toggle(isOn: $motionArtworkAutoplay) {
                SettingsRowTitle("Album and Artist Motion Artwork", icon: .init("play.rectangle.fill", .red))
            }
            if #available(iOS 26.0, *) {
                Toggle(isOn: $lockScreenMotion) {
                    SettingsRowTitle("Lock Screen Motion Artwork", icon: .init("lock.fill", .blue))
                }
            }
            Toggle(isOn: $artworkOnCellular) {
                SettingsRowTitle("Download Motion Artwork Over Cellular", icon: .init("antenna.radiowaves.left.and.right", .green))
            }
            Button("Clear Apple Music Cache", role: .destructive) {
                confirmsAppleCacheClear = true
            }
            .disabled(clearingAppleCache)
        } header: {
            SettingsSectionHeader("Apple Music")
        } footer: {
            VStack(alignment: .leading, spacing: LumaSpacing.s) {
                SettingsSectionFooter("When lookup is on, Luma sends album and artist names to Apple to find artwork and descriptions. Saved items can still appear until you clear the cache.")
                SettingsSectionFooter("Album, song, and artist names appear and can be searched in your app language when Apple Music lists them. Your server’s files are not changed.")
            }
        }
    }

    private var appSection: some View {
        Section {
            SettingsNavigationRow("Current Playback", icon: .init("play.circle.fill", .red)) { CurrentPlaybackSettingsView() }
            SettingsNavigationRow("Sharing", icon: .init("square.and.arrow.up", .blue)) { SharingSettingsView() }
            SettingsNavigationRow("Help & Support", icon: .init("questionmark.circle.fill", .blue)) { HelpSettingsView() }
            SettingsActionRow("System Permissions", icon: .init("hand.raised.fill", .blue)) { LumaSystemSettings.openAppSettings() }
            SettingsNavigationRow("Advanced", icon: .init("gearshape.2.fill", .gray)) { AdvancedSettingsView() }
            SettingsNavigationRow("About", icon: .init("info.circle.fill", .gray)) { AboutSettingsView() }
        } header: {
            SettingsSectionHeader("App")
        }
    }

    private var transitionValue: String {
        (container?.crossfadeSettings.mode ?? TrackTransitionSettings.defaultMode).choiceTitle
    }
}
