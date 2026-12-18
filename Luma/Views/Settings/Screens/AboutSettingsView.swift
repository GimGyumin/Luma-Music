// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// App information and support links, on their own screen instead of at the
/// bottom of the settings list.
struct AboutSettingsView: View {
    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
    }

    private var buildIdentifier: String {
        Bundle.main.infoDictionary?["LumaBuildIdentifier"] as? String
            ?? Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
    }

    private var copyright: String {
        Bundle.main.infoDictionary?["NSHumanReadableCopyright"] as? String ?? "© 2026 Kyumin"
    }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: LumaAppIdentity.bundleDisplayName)
                        .font(.title3.weight(.semibold))
                    Text(verbatim: "\(version) (\(buildIdentifier))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .padding(.vertical, 4)
            }

            Section {
                SettingsValueRow("Copyright", value: copyright)
                SettingsValueRow("License", value: "MPL-2.0")
                Link(destination: LumaURLs.repository) {
                    SettingsRowTitle("Source Code")
                }
                FeatureGuideLink(guide: .privacy, title: "개인정보 보호에 관하여")

                DisclosureGroup {
                    ForEach(OpenSourceComponent.all) { component in
                        NavigationLink {
                            ScrollView {
                                Text(verbatim: component.noticeText)
                                    .font(.system(.caption, design: .monospaced))
                                    .textSelection(.enabled)
                                    .padding()
                            }
                            .navigationTitle(Text(verbatim: component.name))
                        } label: {
                            // Proper names and license identifiers are not translated.
                            LabeledContent {
                                Text(verbatim: component.summary)
                            } label: {
                                Text(verbatim: component.name)
                            }
                        }
                    }
                } label: {
                    Text("Open Source")
                }
            } header: {
                SettingsSectionHeader("Information")
            } footer: {
                SettingsSectionFooter("Listening history, downloads, cache, and server passwords stay on this device.")
            }
        }
        .formStyle(.grouped)
        .modifier(SettingsSubpageStyle())
        .navigationTitle(Text("About"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Third-party software shipped in the app binary. Each entry opens the full
/// license text bundled in Resources/Licenses. Keep in sync with
/// THIRD-PARTY-NOTICES.md and DEPENDENCY-LICENSES.md.
struct OpenSourceComponent: Identifiable {
    let name: String
    let summary: String
    let licenseFile: String
    let attribution: String
    var id: String { name }

    var noticeText: String {
        let text = Bundle.main.url(forResource: licenseFile, withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        return attribution + "\n\n" + text
    }

    static let all: [OpenSourceComponent] = [
        .init(name: "Luma", summary: "MPL-2.0", licenseFile: "Luma-MPL-2.0",
              attribution: "Luma — © 2026 Mathieu Dubart; Luma modifications © 2026 Kyumin."),
        .init(name: "AudioStreaming", summary: "MIT — Dimitris C.", licenseFile: "AudioStreaming-MIT",
              attribution: "https://github.com/dimitris-c/AudioStreaming (1.4.5, modified; see LUMA_PATCHES.md)"),
        .init(name: "SwiftSonic", summary: "MIT — Mathieu Dubart", licenseFile: "SwiftSonic-MIT",
              attribution: "https://github.com/MathieuDubart/swiftsonic"),
        .init(name: "libogg", summary: "BSD-3-Clause — Xiph.Org", licenseFile: "Xiph-ogg-BSD-3-Clause",
              attribution: "Xiph.Org libogg, binary distribution by sbooth/ogg-binary-xcframework 0.1.2"),
        .init(name: "libvorbis", summary: "BSD-3-Clause — Xiph.Org", licenseFile: "Xiph-vorbis-BSD-3-Clause",
              attribution: "Xiph.Org libVorbis 1.3.7, binary distribution by sbooth/vorbis-binary-xcframework 0.1.2"),
        .init(name: "Firebase", summary: "Apache-2.0 — Google LLC", licenseFile: "Firebase-Google-Apache-2.0",
              attribution: "Firebase iOS SDK 13.2.0 (Core, Crashlytics, Performance, Installations, Sessions, Remote Config interop), GoogleUtilities 8.1.5, GoogleDataTransport 10.1.1 and Promises 2.4.1 — © Google LLC."),
        .init(name: "nanopb", summary: "Zlib — Petteri Aimonen", licenseFile: "nanopb-Zlib",
              attribution: "nanopb 2.30910.1 (used by Firebase)"),
        .init(name: "IsAppEncrypted", summary: "MIT — Landon J. Fuller", licenseFile: "IsAppEncrypted-MIT",
              attribution: "Bundled in GoogleUtilities (third_party/IsAppEncrypted)"),
        .init(name: "libunwind (dwarf.h)", summary: "MIT — Hewlett-Packard", licenseFile: "libunwind-MIT",
              attribution: "Bundled in Firebase Crashlytics (third_party/libunwind). Copyright (c) 2003-2005 Hewlett-Packard Development Company, L.P."),
        .init(name: "Lyricify Backgrounds", summary: "Apache-2.0 — WXRIW and contributors",
              licenseFile: "Lyricify-Apache-2.0",
              attribution: "https://github.com/WXRIW/Lyricify-Backgrounds — layer layout and rotation periods of Luma's animated background follow this project."),
        .init(name: "CMU Pronouncing Dictionary", summary: "BSD-2-Clause — Carnegie Mellon University",
              licenseFile: "CMUdict-BSD-2-Clause", attribution: "Used for English pronunciation guides."),
    ]
}
