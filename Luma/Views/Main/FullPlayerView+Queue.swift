// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Combine
import AppIntents
import SwiftUI
import SwiftData
import SwiftSonic
import OSLog
import AVKit
import AVFoundation

extension FullPlayerView {
    @ViewBuilder
    func desktopQueuePanel(_ state: PlayerState) -> some View {
        if usesIPadPlayerLayout {
            InlineQueueList(playerState: state, contentColor: primaryInk,
                            secondaryContentColor: .white.opacity(0.78), iPadPanelLayout: true,
                            controlPalette: playerControlPalette)
                .environment(\.colorScheme, .dark)
                .padding(.top, -LumaSpacing.s)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: LumaSpacing.m) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "Continue Playing", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                            .font(.lumaSectionTitle)
                            .foregroundStyle(primaryInk)
                        if let album = state.currentTrack?.shownAlbumName, !album.isEmpty {
                            Text("From \(album)")
                                .font(.lumaCaption)
                                .foregroundStyle(secondaryInk)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: LumaSpacing.m) {
                        queueHeaderToggle(
                            "infinity",
                            isActive: state.isAutoExtendEnabled,
                            spokenLabel: String(localized: "Auto-extend with Smart Shuffle", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                        ) {
                            Task { await playbackService?.setAutoExtendEnabled(!state.isAutoExtendEnabled) }
                        }

                        queueHeaderToggle(
                            "shuffle",
                            isActive: state.isShuffled,
                            spokenLabel: state.isShuffled ? String(localized: "Shuffle On", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale) : String(localized: "Shuffle Off", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                        ) {
                            Task { await playbackService?.toggleShuffle() }
                        }
                    }
                }
                .padding(.trailing, LumaSpacing.l)
                .padding(.bottom, LumaSpacing.m)

                InlineQueueList(
                    playerState: state,
                    contentColor: primaryInk,
                    secondaryContentColor: secondaryInk,
                    loadArtwork: true
                )
                .environment(\.colorScheme, queueColorScheme)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.trailing, LumaSpacing.l)

                queueStatusLine(state)
                    .padding(.trailing, LumaSpacing.l)
                    .padding(.vertical, LumaSpacing.s)
            }
        }
    }

    /// Small glyph toggle in the wide queue header; accent-coloured while on.
    private func queueHeaderToggle(
        _ symbolName: String,
        isActive: Bool,
        spokenLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            HapticFeedback.light.trigger()
            action()
        } label: {
            Image(systemName: symbolName)
                .font(.system(size: 16, weight: .semibold, design: .default))
                .foregroundStyle(isActive ? Color.lumaAccent : secondaryInk)
                .frame(width: 36, height: 36, alignment: .center)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spokenLabel)
    }

    func flowingQueueContent(_ state: PlayerState) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: LumaSpacing.m) {
                Button(action: closePlayerPanel) {
                    Color.clear.frame(width: 64, height: 64).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Now Playing"))
                .matchedGeometryEffect(id: "queueCover", in: queueMorphSpace, isSource: surface == .queue)

                TrackInfoSection(
                    playerState: state,
                    container: container,
                    contentColor: primaryInk,
                    secondaryContentColor: secondaryInk,
                    glassTint: vm.glassTint,
                    layout: .lyricsHeader,
                    showLyrics: false,
                    showsCoverThumbnail: false,
                    showsFavoriteStar: true,
                    lyricsViewModel: nil
                )
            }
            .padding(.horizontal, LumaSpacing.l)
            .padding(.top, LumaSpacing.s)

            queuePills(state)
                .padding(.horizontal, LumaSpacing.l)
                .padding(.top, LumaSpacing.m)
                .padding(.bottom, LumaSpacing.s)

            InlineQueueList(
                playerState: state,
                contentColor: primaryInk,
                secondaryContentColor: secondaryInk,
                loadArtwork: true
            )
            .environment(\.colorScheme, queueColorScheme)
            .frame(maxWidth: .infinity, minHeight: 120, maxHeight: .infinity)

        }
    }

    func isQueueVisible(_ state: PlayerState) -> Bool {
        surface == .queue && !state.isLiveStream
    }

    func queuePills(_ state: PlayerState) -> some View {
        HStack(spacing: usesWidePlayerLayout ? LumaSpacing.s : 13) {
            queuePill(state.isShuffled ? "Shuffle On" : "Shuffle Off",
                      systemImage: "shuffle", isActive: state.isShuffled) {
                Task { await playbackService?.toggleShuffle() }
            }
            queuePill("Repeat", systemImage: state.repeatMode.systemImage,
                      isActive: state.repeatMode != .off) {
                Task { await playbackService?.setRepeatMode(state.repeatMode.next) }
            }
            queuePill("Auto-extend with Smart Shuffle", systemImage: "infinity",
                      isActive: state.isAutoExtendEnabled) {
                Task { await playbackService?.setAutoExtendEnabled(!state.isAutoExtendEnabled) }
            }
            // Follows the Song Transitions setting: Crossfade when it is chosen,
            // AutoMix otherwise (Gapless or Off).
            let transitions = container?.crossfadeSettings
            let crossfades = transitions?.queueBlendMode == .crossfade
            // Hi-Res Lossless rules out blending: the button dims and explains why.
            let blocked = container?.streamingSettings.blocksTrackBlending == true
            queuePill(crossfades ? "Crossfade" : "AutoMix",
                      glyph: crossfades ? .crossfade : .autoMix,
                      isActive: !blocked && transitions?.isQueueBlendOn == true) {
                guard !blocked else {
                    blendUnavailable = crossfades ? .crossfade : .autoMix
                    return
                }
                guard let transitions else { return }
                transitions.toggleQueueBlend()
                Task { await playbackService?.crossfadeSettingsDidChange() }
            }
            .opacity(blocked ? 0.45 : 1)
        }
        .queueBlendUnavailableAlert($blendUnavailable)
    }

    private func queuePill(_ title: LocalizedStringKey, systemImage: String, isActive: Bool,
                           action: @escaping () -> Void) -> some View {
        queuePill(title, glyph: .system(systemImage), isActive: isActive, action: action)
    }

    private func queuePill(_ title: LocalizedStringKey, glyph: PlayerQueueModeButton.Glyph, isActive: Bool,
                           action: @escaping () -> Void) -> some View {
        // Phone landscape follows Apple Music's neutral white capsules; the wider
        // iPad/macOS layout keeps the accent-tinted pills.
        PlayerQueueModeButton(glyph: glyph, isActive: isActive, label: title,
            compact: !usesWidePlayerLayout || usesPhoneLandscape, contentColor: primaryInk,
            secondaryContentColor: secondaryInk, palette: playerControlPalette, action: action)
    }

    private func queueStatusLine(_ state: PlayerState) -> some View {
        let remaining = max(state.queue.count - state.currentIndex - 1, 0)
        var parts = ["\(remaining) up next"]
        switch state.repeatMode {
        case .all: parts.append("Repeating all")
        case .one: parts.append("Repeating one")
        case .off: break
        }
        if state.isShuffled { parts.append("Shuffled") }
        if state.isAutoExtendEnabled { parts.append("Auto-extend on") }
        return Text(parts.joined(separator: " · "))
            .font(.lumaCaption)
            .foregroundStyle(secondaryInk)
            .frame(maxWidth: .infinity, alignment: .leading)
            .lineLimit(1)
    }
}
