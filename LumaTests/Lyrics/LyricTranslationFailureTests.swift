// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import Luma

@Suite("Translation recovery presentation") @MainActor
struct LyricTranslationFailureTests {
    @Test func modelRefusalOffersStandardTranslationWithoutRepeatingTheRequest() {
        let failure = LyricTranslationFailure.from(
            AppleIntelligenceLyricsTranslator.TranslationError.contentUnavailable, customPrompt: true)
        #expect(!failure.canRetry)
        #expect(failure.offersStandardTranslation)
        #expect(!failure.message.localizedCaseInsensitiveContains("guardrail"))
    }

    @Test func providerDiagnosticsNeverBecomeUserVisible() {
        let failure = LyricTranslationFailure.from(TranslationError.networkError("private response token=secret"), customPrompt: false)
        #expect(!failure.message.contains("secret"))
        #expect(failure.canRetry)
        #expect(!failure.offersStandardTranslation)
    }

    @Test func credentialsRequireUserActionInsteadOfABlindRetry() {
        let failure = LyricTranslationFailure.from(TranslationError.invalidAPIKey, customPrompt: false)
        #expect(!failure.canRetry)
    }
}
