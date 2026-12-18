// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

protocol LyricsTranslator {
    func translate(lyrics: [String], sourceLanguage: String, targetLanguage: String) async throws -> [String]
}

enum TranslationError: LocalizedError {
    case invalidAPIKey
    case billingInactive
    case rateLimited
    case networkError(String)
    case parsingError
    case lineCountMismatch(expected: Int, actual: Int)

    var errorDescription: String? {
        switch self {
        case .invalidAPIKey:
            return String(localized: "The OpenAI API key is invalid or empty.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case .billingInactive:
            return String(localized: "OpenAI billing is inactive. Add a payment method at platform.openai.com.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case .rateLimited:
            return String(localized: "OpenAI rate limit reached. Try again in a moment.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case .networkError:
            return String(localized: "Couldn’t reach OpenAI. Check the connection and try again.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case .parsingError:
            return String(localized: "Couldn’t read the translation results.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case .lineCountMismatch:
            return String(localized: "The translation didn’t match the lyrics. Try again.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        }
    }
}
