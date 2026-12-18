// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// Native help destination shared by Settings and feature-specific "Learn More" rows.
struct HelpSettingsView: View {
    private var version: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
        let build = Bundle.main.infoDictionary?["LumaBuildIdentifier"] as? String ?? ""
        return build.isEmpty ? short : "\(short) (\(build))"
    }

    private var feedbackBody: String {
        let template = String(
            localized: "## What were you trying to do?\n\n\n## What happened?\n\n\n## Steps to Reproduce\n1. \n2. \n3. \n\n## Environment\n- Luma Music: %@\n- Device / OS: \n- Audio format: \n\n> Diagnostic logs and the server address are not attached automatically. Review and attach them yourself if needed.",
            bundle: AppUILanguage.localizationBundle,
            locale: AppUILanguage.locale
        )
        return String(format: template, version)
    }

    var body: some View {
        Form {
            Section {
                SettingsActionRow("GitHub에서 보기", subtitle: "Luma Music 소스와 릴리스") {
                    ExternalLinkOpener.openTrusted(LumaURLs.repository)
                }
                SettingsActionRow("피드백 보내기", subtitle: "버그, 기능 제안, UI·재생 문제") {
                    ExternalLinkOpener.openTrusted(
                        LumaURLs.newIssue(
                            title: "[Feedback] Luma Music \(version)",
                            body: feedbackBody
                        )
                    )
                }
            } header: {
                SettingsSectionHeader("도움말 및 지원")
            } footer: {
                SettingsSectionFooter("문제를 재현하는 방법과 사용 중인 기기 및 오디오 형식을 적어 주십시오. 토큰, 서버 암호, 비공개 URL은 올리지 마십시오.")
            }

            Section {
                ForEach(GuideCatalog.all) { guide in
                    NavigationLink {
                        GuideView(guide: guide.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(guide.title).font(.lumaBody)
                            Text(guide.subtitle).font(.lumaCaption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
            } header: {
                SettingsSectionHeader("가이드")
            }
        }
        .formStyle(.grouped)
        .modifier(SettingsSubpageStyle())
        .navigationTitle(Text("도움말"))
        .navigationBarTitleDisplayModeInline()
    }
}

/// Compact feature-level link. Reuses the existing settings row/typography language.
struct FeatureGuideLink: View {
    let guide: GuideID
    var title: LocalizedStringKey = "이 기능에 관하여"

    var body: some View {
        SettingsNavigationRow(title) {
            GuideView(guide: guide)
        }
    }
}
