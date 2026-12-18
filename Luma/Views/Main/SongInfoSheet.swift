// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic

#if canImport(FoundationModels)
import FoundationModels
#endif

struct SongInfoSheet: View {
    let song: DisplayableSong
    var lyricsLines: [String] = []

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appContainer) private var container

    @State private var credits = SongCredits()
    @State private var isLoadingExternalCredits = false
    @State private var aiInsight: String?
    @State private var resolvedLyrics: [String] = []
    @State private var isLoadingCredits = true
    @State private var isGeneratingAI = false
    @State private var aiProgress: Double = 0
    @State private var aiStatus: String = ""
    @State private var aiError: String?

    private var displayedLyrics: [String] {
        resolvedLyrics.isEmpty ? lyricsLines : resolvedLyrics
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: LumaSpacing.s) {
                        CoverArtView(id: song.effectiveCoverArtId, size: 600)
                            .frame(width: 200, height: 200)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .accessibilityHidden(true)
                        Text(song.shownTitle)
                            .font(.title2.weight(.semibold))
                            .multilineTextAlignment(.center)
                        Text(subtitleLine)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, LumaSpacing.s)
                    .listRowBackground(Color.clear)
                    .accessibilityElement(children: .combine)
                }

                creditSections

                Section {
                    if isGeneratingAI {
                        VStack(alignment: .leading, spacing: LumaSpacing.s) {
                            ProgressView(value: aiProgress, total: 1.0)
                                .tint(Color.lumaAccent)
                            Text(aiStatus)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    } else if let aiInsight {
                        Text(aiInsight)
                            .font(.body)
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                    } else if let aiError {
                        Text(aiError)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Button(String(localized: "Try Again", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)) {
                            Task { await generateAIInsight() }
                        }
                    } else {
                        Button(String(localized: "Generate with Apple Intelligence", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)) {
                            Task { await generateAIInsight() }
                        }
                    }
                } header: {
                    Text(String(localized: "About & Lyrics", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                } footer: {
                    Text(String(localized: "Searches Wikipedia and MusicBrainz about this track, then summarizes that research and explains the lyrics.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                }

                if !displayedLyrics.isEmpty {
                    Section(String(localized: "Lyrics", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)) {
                        Text(displayedLyrics.joined(separator: "\n"))
                            .font(.body)
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                    }
                }

                Section(String(localized: "Audio", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)) {
                    ForEach(audioSpecRows, id: \.label) { row in
                        LabeledContent(row.label) {
                            Text(row.value)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                }
            }
            .navigationTitle(String(localized: "Song Info", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            .navigationBarTitleDisplayModeInline()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    LumaToolbarCloseButton { dismiss() }
                }
            }
            .task {
                await loadCredits()
                if aiInsight == nil {
                    await generateAIInsight()
                }
            }
        }
    }

    private var audioSpecRows: [(label: String, value: String)] {
        var rows: [(String, String)] = []
        if let quality = AudioQualityClassifier.classify(song) {
            rows.append((String(localized: "Quality", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), quality.title))
            rows.append((String(localized: "Detail", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), quality.detailLine))
        }
        if let format = song.audioFormat, !format.isEmpty {
            rows.append((String(localized: "Format", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), format.uppercased()))
        } else if let contentType = song.contentType, !contentType.isEmpty {
            rows.append((String(localized: "Format", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), contentType))
        }
        if let bitRate = song.bitRate, bitRate > 0 {
            rows.append((String(localized: "Bit rate", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), "\(bitRate) kbps"))
        }
        if let bitDepth = song.bitDepth, bitDepth > 0 {
            rows.append((String(localized: "Bit depth", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), "\(bitDepth)-bit"))
        }
        if let sampleRate = song.samplingRate, sampleRate > 0 {
            let khz = Double(sampleRate) / 1000.0
            rows.append((String(localized: "Sample rate", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), String(format: "%.1f kHz", khz)))
        }
        if let channels = song.channelCount, channels > 0 {
            rows.append((String(localized: "Channels", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), "\(channels)"))
        }
        if song.duration > 0 {
            rows.append((String(localized: "Duration", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), Self.formatDuration(song.duration)))
        }
        if let isrc = song.isrc, !isrc.isEmpty {
            rows.append((String(localized: "ISRC", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), isrc))
        }
        if rows.isEmpty {
            rows.append((String(localized: "Audio", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), String(localized: "Unavailable", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)))
        }
        return rows
    }

    private static func formatDuration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        let m = total / 60
        let s = total % 60
        return String(format: "%d:%02d", m, s)
    }

    private var subtitleLine: String {
        [song.shownArtist, song.shownAlbumName, song.year.map(String.init)].compactMap { $0 }
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func text(_ key: String) -> String {
        String(localized: String.LocalizationValue(key), bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }

    private func roleLabel(_ raw: String) -> String {
        CreditRoleCatalog.roleKey(raw).map(text) ?? raw.replacingOccurrences(of: "_", with: " ").localizedCapitalized
    }

    @ViewBuilder
    private var creditSections: some View {
        if (song.workName?.isEmpty == false) || (song.movementLabel?.isEmpty == false) {
            Section(text("Work")) {
                if let work = song.workName, !work.isEmpty { LabeledContent(text("Work"), value: work) }
                if let movement = song.movementLabel, !movement.isEmpty { LabeledContent(text("Movement"), value: movement) }
            }
        }
        let visible = CreditSection.allCases.filter { !credits.people(in: $0).isEmpty }
        if visible.isEmpty {
            Section(text("Credits")) {
                if isLoadingCredits || isLoadingExternalCredits {
                    ProgressView().frame(maxWidth: .infinity)
                        .accessibilityLabel(text("Loading credits"))
                } else {
                    Text(text("No credits are available for this song."))
                        .foregroundStyle(.secondary)
                }
            }
        }
        ForEach(visible, id: \.self) { section in
            Section {
                ForEach(credits.people(in: section)) { person in
                    CreditPersonRow(name: person.name, roles: person.roles.map(roleLabel).joined(separator: ", "))
                }
                if section == visible.last, isLoadingExternalCredits {
                    ProgressView().frame(maxWidth: .infinity)
                        .accessibilityLabel(text("Loading credits"))
                }
            } header: {
                Text(text(section.titleKey))
            } footer: {
                if section == visible.last, credits.sources.contains(.musicBrainz) {
                    Text(text("Some credits are from MusicBrainz."))
                }
            }
        }
    }

    /// Server credits first (instant); MusicBrainz adds what the server lacks.
    private func loadCredits() async {
        isLoadingCredits = true
        var merged = SongCredits()
        if let albumId = song.albumId,
           let album = try? await container?.libraryService.album(id: albumId),
           let full = album.song?.first(where: { $0.id == song.id }) {
            merged = MusicCreditsService.serverCredits(full.contributors ?? [], composer: full.displayComposer)
        } else if let composer = song.displayComposer {
            merged = MusicCreditsService.serverCredits([], composer: composer)
        }
        credits = merged
        isLoadingCredits = false
        if container?.serverState.isOnline != false {
            isLoadingExternalCredits = true
            if let external = await MusicCreditsService.shared.musicBrainzCredits(
                recordingID: song.musicBrainzRecordingID, isrc: song.isrc,
                title: song.title, artist: song.artist, album: song.albumName) {
                for person in external.people {
                    for role in person.roles {
                        merged.add(name: person.name, role: role, section: person.section, source: .musicBrainz)
                    }
                }
                withAnimation(.easeOut(duration: 0.2)) { credits = merged }
            }
            isLoadingExternalCredits = false
        }
        if credits.isEmpty, let artist = song.artist {
            credits.add(name: artist, role: "performer", section: .performers, source: .server)
        }
    }

    private func setAIProgress(_ value: Double, status: String) {
        withAnimation(.easeInOut(duration: 0.22)) {
            aiProgress = value
            aiStatus = status
        }
    }

    private func generateAIInsight() async {
        isGeneratingAI = true
        aiError = nil
        setAIProgress(0.05, status: String(localized: "Preparing…", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        defer { isGeneratingAI = false }

        let result = await SongInsightService.generate(
            song: song,
            seedLyrics: displayedLyrics,
            lyricsService: container?.lyricsService,
            serverId: container?.serverState.activeServer?.id
        ) { progress in
            switch progress {
            case .preparing:
                setAIProgress(0.08, status: String(localized: "Preparing…", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            case .searching:
                setAIProgress(0.28, status: String(localized: "Searching about this song…", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            case .loadingLyrics:
                setAIProgress(0.55, status: String(localized: "Loading lyrics…", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            case .summarizing:
                setAIProgress(0.78, status: String(localized: "Summarizing research…", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            case .finished:
                setAIProgress(1.0, status: String(localized: "Done", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            }
        }

        guard let result else {
            aiError = String(localized: "Couldn’t generate song insight right now.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
            return
        }

        if !result.lyricsLines.isEmpty {
            resolvedLyrics = result.lyricsLines
        }

        let text = formatInsight(result.text)
        if text.isEmpty {
            aiError = String(localized: "Couldn’t generate song insight right now.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        } else {
            aiInsight = text
        }
    }

    private func formatInsight(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.contains("\n---\n") {
            text = text
                .components(separatedBy: "\n---\n")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n\n")
        }
        return text
    }
}

/// Initials avatar, name and roles, like Music's credits list.
private struct CreditPersonRow: View {
    let name: String
    let roles: String

    private var initials: String {
        let words = name.split(whereSeparator: { $0.isWhitespace || $0 == "\"" }).prefix(2)
        return words.compactMap(\.first).map(String.init).joined().uppercased()
    }

    var body: some View {
        HStack(spacing: LumaSpacing.m) {
            Text(initials)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(Circle().fill(Color.secondary.opacity(0.6)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.body)
                Text(roles).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}
