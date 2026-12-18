// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import Luma

@Suite("Trusted help links")
struct LumaURLTests {
    @Test func onlyOfficialGitHubHostsAreAccepted() {
        #expect(LumaURLs.isTrustedGitHubURL(URL(string: "https://github.com/GimGyumin/Luma-Music")!))
        #expect(LumaURLs.isTrustedGitHubURL(URL(string: "https://raw.githubusercontent.com/GimGyumin/Luma-Music/main/docs/guides/ko/pin.md")!))
        #expect(!LumaURLs.isTrustedGitHubURL(URL(string: "https://github.com.evil.example/GimGyumin/Luma-Music")!))
        #expect(!LumaURLs.isTrustedGitHubURL(URL(string: "http://github.com/GimGyumin/Luma-Music")!))
        #expect(!LumaURLs.isTrustedGitHubURL(URL(string: "file:///etc/passwd")!))
    }

    @Test func everyGuideShipsInKoreanAndEnglish() {
        for id in GuideID.allCases {
            for language in ["ko", "en"] {
                #expect(GuideCatalog.document(id, language: language, bundle: LumaTestResources.bundle)?.isEmpty == false,
                        "Missing guide \(language)/\(id.rawValue).md")
            }
        }
    }

    @Test func feedbackURLEncodesTheIssueBodyWithoutSecrets() throws {
        let url = try #require(LumaURLs.newIssue(title: "Bug", body: "line 1\nline 2"))
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items.first { $0.name == "title" }?.value == "Bug")
        #expect(items.first { $0.name == "body" }?.value == "line 1\nline 2")
        #expect(LumaURLs.isTrustedGitHubURL(url))
    }
}
