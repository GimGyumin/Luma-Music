// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import Foundation
import NaturalLanguage

nonisolated struct AppleAlbumEditorial: Equatable, Sendable {
    let text: String
    let language: AppLanguage

    init?(_ raw: String?) {
        guard let text = AlbumMetadataParser.plainTextDescription(from: raw),
              let detected = NLLanguageRecognizer.dominantLanguage(for: text),
              let language = AppLanguage(rawValue: detected.rawValue) else { return nil }
        self.text = text
        self.language = language
    }

    static func resolve(
        catalog: AppleArtworkCatalogEntry?, cachedEnglish: String?, language: AppLanguage, allowNetwork: Bool
    ) async -> Self? {
        let storefrontNote = Self(catalog?.editorialNotes)
        if storefrontNote?.language == language { return storefrontNote }
        let english = storefrontNote?.language == .english ? storefrontNote : Self(cachedEnglish)
        if language == .english, english?.language == .english { return english }
        guard allowNetwork, let release = catalog?.motionCatalog else {
            return english?.language == .english ? english : nil
        }
        if let localized = await fetch(id: release.id, language: language) { return localized }
        guard !Task.isCancelled else { return nil }
        if english?.language == .english { return english }
        return language == .korean ? await fetch(id: release.id, language: .english) : nil
    }

    private static func fetch(id: String, language: AppLanguage) async -> Self? {
        let storefront = language.editorialStorefront
        let provider = await AppleMusicArtworkProvider.provider(for: storefront)
        let page = await provider.albumEditorialNotes(id: id, language: language)
        if let note = Self(page), note.language == language { return note }
        guard !Task.isCancelled else { return nil }
        let catalog = MotionArtworkCatalogID(storefront: storefront, id: id)
        let api = await AppleMusicCatalogService.shared.albumEditorialNotes(catalog: catalog, language: language)
        guard let note = Self(api), note.language == language else { return nil }
        return note
    }
}

extension AppLanguage {
    nonisolated var editorialStorefront: String { self == .korean ? "kr" : "us" }
    nonisolated var editorialLocale: String { self == .korean ? "ko-KR" : "en-US" }
}
