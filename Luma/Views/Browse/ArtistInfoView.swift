// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// The artist "About" page: photo, name, origin, birthday, genres and biography.
struct ArtistInfoView: View {
    let artistName: String
    let coverArtId: String
    let biography: String?
    let genres: [String]
    let musicBrainzId: String?

    @Environment(ArtworkImageCache.self) private var artworkImageCache
    @Environment(DominantColorExtractor.self) private var colorExtractor
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    @State private var dominantColor: Color = .clear
    @State private var facts = ArtistProfileFacts()
    @State private var isLoadingFacts = true

    private static let photoHeight: CGFloat = 360

    private var atmosphere: AlbumAtmosphere {
        AlbumAtmosphere.from(
            dominantColor: dominantColor,
            appearance: AlbumAtmosphere.appearance(
                colorScheme: colorScheme,
                increaseContrast: colorSchemeContrast == .increased
            )
        )
    }
    private var pageColor: Color { atmosphere.isThemed ? atmosphere.pageColor : Color.black }
    private var contentColor: Color { atmosphere.contentColor }
    private var secondaryColor: Color { atmosphere.secondaryContentColor }

    private var trimmedBiography: String {
        (biography ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Labelled facts in display order; unknown ones are left out.
    private var shownFacts: [(label: String, value: String)] {
        [
            (String(localized: "Origin", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), facts.origin),
            (String(localized: "Birthday", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), facts.formattedBirthDate)
        ].compactMap { label, value in value.map { (label, $0) } }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                photo
                Text(artistName)
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(contentColor)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, LumaSpacing.s)
                    .padding([.horizontal, .bottom], LumaSpacing.l)
                VStack(alignment: .leading, spacing: LumaSpacing.l) {
                    if isLoadingFacts && shownFacts.isEmpty && genres.isEmpty {
                        ProgressView()
                            .tint(secondaryColor)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        factsGrid
                    }
                    if !trimmedBiography.isEmpty {
                        Text(trimmedBiography)
                            .font(.body)
                            .foregroundStyle(contentColor.opacity(0.92))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .padding(.top, LumaSpacing.s)
                    }
                }
                .padding(.horizontal, LumaSpacing.l)
                .padding(.bottom, LumaSpacing.xxxl)
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .lumaSoftTopScrollEdge()
        .background(pageColor.ignoresSafeArea())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .lumaImmersiveStatusBar(colorScheme: atmosphere.preferredColorScheme)
        .lumaStatusBarScrim(isLightPage: atmosphere.isLight)
        .environment(\.colorScheme, atmosphere.preferredColorScheme ?? colorScheme)
        .chromeAppearance(atmosphere.preferredColorScheme)
        .miniPlayerBottomMargin()
        .task(id: coverArtId) { await resolvePageColor() }
        .task(id: "\(musicBrainzId ?? "")|\(artistName)") { await loadFacts() }
    }

    private var photo: some View {
        PlaylistThemedBackground(
            coverArtId: coverArtId, coverImage: nil, theme: atmosphere.heroTheme, heroHeight: Self.photoHeight,
            contentMode: .fill, meltTargetColor: pageColor, melt: .soft
        )
        .frame(height: Self.photoHeight)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var factsGrid: some View {
        if !shownFacts.isEmpty || !genres.isEmpty {
            VStack(alignment: .leading, spacing: LumaSpacing.l) {
                if !shownFacts.isEmpty {
                    HStack(alignment: .top, spacing: LumaSpacing.l) {
                        ForEach(shownFacts, id: \.label) { fact in
                            VStack(alignment: .leading, spacing: LumaSpacing.xs) {
                                factLabel(fact.label)
                                Text(fact.value)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(contentColor)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                if !genres.isEmpty {
                    VStack(alignment: .leading, spacing: LumaSpacing.s) {
                        factLabel(String(localized: "Genre", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                        genrePills
                    }
                }
            }
        }
    }

    private func factLabel(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(secondaryColor)
    }

    private var genrePills: some View {
        HStack(spacing: LumaSpacing.s) {
            ForEach(genres, id: \.self) { genre in
                Text(genre)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(contentColor)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(contentColor.opacity(0.12), in: Capsule())
            }
        }
    }

    // MARK: - Loading

    private func resolvePageColor() async {
        let known = colorExtractor.dominantColor(for: coverArtId, image: nil)
        guard known == .clear else {
            dominantColor = known
            return
        }
        guard let photo = await artworkImageCache.load(coverArtId: coverArtId, tier: .hero) else { return }
        // Off the main actor: analysing a hero-sized photo takes tens of milliseconds, right while
        // the page opens.
        let palette = await Task.detached(priority: .utility) {
            AlbumColorAnalyzer.generateArtworkPalette(from: photo, bottomStrip: false)
        }.value
        guard !Task.isCancelled, let palette else { return }
        let color = colorExtractor.dominantColor(for: coverArtId, analyzed: palette)
        withAnimation(LumaAnimation.theme) { dominantColor = color }
    }

    private func loadFacts() async {
        isLoadingFacts = true
        defer { isLoadingFacts = false }
        let enrich = UserDefaults.standard.object(forKey: AppleMusicSettings.enrichKey) as? Bool ?? true
        guard enrich else { return }
        facts = await ExternalDescriptionService.shared.artistProfileFacts(
            artistName: artistName,
            musicBrainzId: musicBrainzId
        )
    }
}
