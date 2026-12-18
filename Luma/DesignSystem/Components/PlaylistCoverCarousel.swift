// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Cover carousel for the create and edit playlist screens, laid out like Music's:
/// a photo card first, then generated covers in suggested colours with the
/// playlist title set into each card. Square cards snap and peek; a camera glyph
/// followed by page dots sits below.
///
/// Pure render + callbacks — the caller owns the selection.
struct PlaylistCoverCarousel: View {
    /// Live title set into the generated cards.
    let title: String
    /// Suggested generated covers, in display order (see `PlaylistCoverSuggestions`).
    let gradientOptions: [PlaylistGradientSpec]
    let selectedGradient: PlaylistGradientSpec?
    let isPhotoSelected: Bool
    var photoPreview: PlatformImage?
    var showsPhotoOption = true
    /// Edit flow: the playlist's current photo/server cover, offered as a card.
    var currentCoverArtId: String? = nil
    var isCurrentSelected: Bool = false
    var onSelectCurrent: () -> Void = {}
    /// Focus the photo card (swipe settled there) — no picker.
    var onSelectPhoto: () -> Void = {}
    /// Explicit request to open the picker (tap the photo card or the camera glyph).
    var onRequestPhotoPicker: () -> Void = {}
    let onSelectGradient: (PlaylistGradientSpec) -> Void

    /// The card the scroll view has settled on; drives the page dots and the selection callbacks.
    @State private var visibleCard: CoverOption?

    enum CoverOption: Hashable {
        case photo, current
        case gradient(Int)
    }

    /// Cards in display order: the photo slot, the current cover, then every suggestion.
    private var cards: [CoverOption] {
        let photoSlot: [CoverOption] = showsPhotoOption ? [.photo] : []
        let currentSlot: [CoverOption] = currentCoverArtId == nil ? [] : [.current]
        return photoSlot + currentSlot + gradientOptions.indices.map { CoverOption.gradient($0) }
    }

    /// The card that matches the caller's selection. A generated cover wins over the photo flags.
    private var selectedOption: CoverOption? {
        if let selectedGradient, let index = gradientOptions.firstIndex(of: selectedGradient) {
            return .gradient(index)
        }
        switch (isPhotoSelected, isCurrentSelected && currentCoverArtId != nil) {
        case (true, _): return .photo
        case (false, true): return .current
        case (false, false): return nil
        }
    }

    /// Card side as a share of the carousel width; the rest is split into the two peeks.
    private static let cardWidthRatio: CGFloat = 0.74
    private let placeholderTitle = String(localized: "Playlist Title", bundle: AppUILanguage.localizationBundle,
                                          locale: AppUILanguage.locale)

    var body: some View {
        VStack(spacing: LumaSpacing.l) {
            GeometryReader { proxy in
                cardStrip(width: proxy.size.width)
            }
            .aspectRatio(1 / Self.cardWidthRatio, contentMode: .fit)

            pageIndicator
        }
        .onAppear { visibleCard = selectedOption ?? cards.first }
        .onChange(of: selectedGradient) { _, _ in
            // Suggestions can arrive after the first frame (artwork colours). Keep
            // the visible card on the selection instead of the stale index.
            guard let target = selectedOption, target != visibleCard else { return }
            visibleCard = target
        }
        .onChange(of: visibleCard) { _, settled in
            guard let settled, settled != selectedOption else { return }
            apply(settled)
        }
    }

    /// The snapping row of square cards, inset so neighbours peek in on both sides.
    private func cardStrip(width: CGFloat) -> some View {
        let side = width * Self.cardWidthRatio
        let peek = max(0, (width - side) / 2)
        return ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: LumaSpacing.m) {
                ForEach(cards, id: \.self) { entry in
                    card(entry)
                        .frame(width: side, height: side)
                        .id(entry)
                }
            }
            .scrollTargetLayout()
        }
        .contentMargins(.horizontal, peek, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $visibleCard)
    }

    // MARK: - Card

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: LumaCornerRadius.large, style: .continuous)
    }

    private func card(_ entry: CoverOption) -> some View {
        ZStack {
            cardFace(entry)
        }
        .clipShape(cardShape)
        .contentShape(cardShape)
        .onTapGesture { tapped(entry) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenName(for: entry))
        .accessibilityAddTraits(entry == selectedOption ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder
    private func cardFace(_ entry: CoverOption) -> some View {
        switch entry {
        case .current:
            if let currentCoverArtId {
                CoverArtView(id: currentCoverArtId, size: 600)
            }
        case .photo:
            if let preview = photoPreview {
                Image(platformImage: preview)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            } else {
                photoPlaceholder
            }
        case .gradient(let index):
            if let spec = suggestion(at: index) {
                // Lightweight shaders: the full mesh stalled sheet presentation.
                PlaylistGradientCoverArt(spec: spec, title: title,
                                         lightweight: true, placeholder: placeholderTitle)
                    .drawingGroup(opaque: true)
            }
        }
    }

    /// Empty photo card: a faint fill with a white disc holding the photo glyph.
    @ViewBuilder
    private var photoPlaceholder: some View {
        Color.secondary.opacity(0.14)
        Circle().fill(.white).frame(width: 72, height: 72)
            .overlay {
                Image(systemName: "photo").font(.system(size: 26, weight: .semibold)).foregroundStyle(.black)
            }
            .accessibilityHidden(true)
    }

    private func spokenName(for entry: CoverOption) -> String {
        let bundle = AppUILanguage.localizationBundle
        let locale = AppUILanguage.locale
        switch entry {
        case .photo:
            return String(localized: "Choose Photo", bundle: bundle, locale: locale)
        case .current:
            return String(localized: "Current Cover", bundle: bundle, locale: locale)
        case .gradient(let index):
            return String(localized: "Cover \(index + 1)", bundle: bundle, locale: locale)
        }
    }

    private func tapped(_ entry: CoverOption) {
        withAnimation(.snappy) { visibleCard = entry }
        guard entry == .photo else { return }
        onRequestPhotoPicker()
    }

    // MARK: - Camera + dots

    private var pageIndicator: some View {
        HStack(spacing: 8) {
            ForEach(cards, id: \.self) { entry in
                indicator(for: entry, isCurrent: entry == visibleCard)
            }
        }
    }

    /// The photo slot shows as a camera button; every other card as a dot.
    @ViewBuilder
    private func indicator(for entry: CoverOption, isCurrent: Bool) -> some View {
        if entry == .photo {
            Button {
                onRequestPhotoPicker()
            } label: {
                Image(systemName: "camera.fill").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isCurrent ? Color.primary : Color.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Choose Photo"))
        } else {
            Circle()
                .fill(isCurrent ? Color.primary : Color.secondary.opacity(0.35))
                .frame(width: 7, height: 7).accessibilityHidden(true)
        }
    }

    // MARK: - Selection

    /// The suggestion behind a card, or nil when the list shrank under it.
    private func suggestion(at index: Int) -> PlaylistGradientSpec? {
        gradientOptions.indices.contains(index) ? gradientOptions[index] : nil
    }

    private func apply(_ settled: CoverOption) {
        switch settled {
        case .photo:
            onSelectPhoto()
        case .current:
            onSelectCurrent()
        case .gradient(let index):
            if let spec = suggestion(at: index) { onSelectGradient(spec) }
        }
    }
}
