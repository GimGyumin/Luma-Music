// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import SwiftSonic

struct CurrentPlaybackSettingsView: View {
    @Environment(\.appContainer) private var container
    @Environment(\.scenePhase) private var scenePhase
    @State private var details: PlaybackDetails?

    private struct RefreshKey: Equatable {
        let isActive: Bool
        let trackID: String?
        let radioID: String?
    }

    private func localized(_ key: String) -> String {
        String(localized: String.LocalizationValue(key), bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }

    var body: some View {
        Form {
            if let state = container?.playerState, state.currentTrack != nil || state.currentRadio != nil {
                Section {
                    if let song = state.currentTrack {
                        Text(song.shownTitle).font(.headline)
                        if let artist = song.shownArtist { Text(artist).foregroundStyle(.secondary) }
                    } else if let radio = state.currentRadio {
                        Text(radio.name).font(.headline)
                    }
                }
                if let details {
                    Section {
                        LabeledContent("Playback source", value: localized(details.location.rawValue))
                        LabeledContent("Playback method", value: details.method.usesOriginalName
                            ? details.method.rawValue : localized(details.method.rawValue))
                        LabeledContent("Playback engine", value: details.engine)
                        if details.isMixingTracks {
                            LabeledContent("Song Transitions", value: localized("Mixing two tracks"))
                        } else if details.usesTransitionFallback {
                            LabeledContent("Song Transitions", value: localized("Overlap unavailable for this playback path"))
                        }
                        if let mix = details.lastAutoMix {
                            LabeledContent("Last AutoMix transition", value: localized(mix.style.displayKey))
                            if mix.duration > 0 {
                                LabeledContent("Transition length",
                                    value: String(format: localized("%.1f s"), locale: AppUILanguage.locale, mix.duration))
                            }
                            if mix.incomingRate != 1 {
                                LabeledContent("Tempo match", value: String(format: "%+.1f %%", (mix.incomingRate - 1) * 100))
                            }
                        }
                        if details.incomingOverlapSeconds > 0 {
                            LabeledContent("Overlap with previous song",
                                value: String(format: localized("%.1f s"), locale: AppUILanguage.locale, details.incomingOverlapSeconds))
                        }
                        if let sampleRate = details.audioSessionSampleRate {
                            LabeledContent("Audio session sample rate", value: "\(Int(sampleRate)) Hz")
                        }
                        LabeledContent("ReplayGain", value: localized(details.replayGainStatus.rawValue))
                        if details.replayGainStatus == .applied {
                            LabeledContent("Applied gain", value: String(format: "%+.1f dB", details.appliedGainDB))
                        }
                        if details.gainSource != .none {
                            LabeledContent("Loudness source", value: details.gainSource.rawValue)
                        }
                        if details.clippingPrevented {
                            LabeledContent("Peak limiting", value: "Gain reduced below full scale")
                        }
                        if let codec = details.actualCodec {
                            LabeledContent("Actual codec", value: codec)
                        }
                        if let delivery = details.delivery, !delivery.summary.isEmpty {
                            LabeledContent("Delivered format", value: delivery.summary)
                        }
                        if let observation = details.streamObservation {
                            if let throughput = observation.throughputKbps {
                                LabeledContent("Measured throughput", value: "\(throughput) kbps")
                            }
                            if observation.numberOfStalls > 0 {
                                LabeledContent("Stream stalls", value: "\(observation.numberOfStalls)")
                            }
                        }
                        LabeledContent("Spatial audio", value: details.spatialOutput.label)
                        if let codec = details.requestedCodec {
                            LabeledContent("Requested codec", value: codec)
                        }
                        if let bitrate = details.bitRateLimitKbps {
                            LabeledContent("Requested bitrate limit", value: "\(bitrate) kbps")
                        }
                        if let format = details.localFileFormat {
                            LabeledContent("Local file format", value: format)
                        }
                    } footer: {
                        SettingsSectionFooter("These details describe the current playback request. The source format and requested codec may differ from the audio returned by your server.")
                    }
                } else {
                    Section { ProgressView(String(localized: "Preparing playback…", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)) }
                }
                if let song = state.currentTrack {
                    Section {
                        if let format = song.audioFormat, !format.isEmpty {
                            LabeledContent("Source format", value: format.uppercased())
                        }
                        if let bitRate = song.bitRate, bitRate > 0 {
                            LabeledContent("Source bitrate", value: "\(bitRate) kbps")
                        }
                        if let sampleRate = song.samplingRate, sampleRate > 0 {
                            LabeledContent("Source sample rate", value: "\(sampleRate) Hz")
                        }
                        if let bitDepth = song.bitDepth, bitDepth > 0 {
                            LabeledContent("Source bit depth", value: "\(bitDepth) bit")
                        }
                    } header: { SettingsSectionHeader("Source audio") }
                }
            } else {
                ContentUnavailableView("Not Playing", systemImage: "waveform",
                    description: Text("Play a song to see its playback method here."))
            }
        }
        .formStyle(.grouped)
        .modifier(SettingsSubpageStyle())
        .navigationTitle(Text("Current Playback"))
        .navigationBarTitleDisplayModeInline()
        .task(id: RefreshKey(isActive: scenePhase == .active,
                            trackID: container?.playerState.currentTrack?.id,
                            radioID: container?.playerState.currentRadio?.id)) {
            details = nil
            guard scenePhase == .active, let player = container?.playerService else { return }
            // Read only while this page is visible. Also catches adaptive retries and gapless
            // transitions without adding observation or polling to the rest of the app.
            while !Task.isCancelled {
                let snapshot = await player.playbackDetails()
                guard !Task.isCancelled else { return }
                if details != snapshot { details = snapshot }
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
    }
}
