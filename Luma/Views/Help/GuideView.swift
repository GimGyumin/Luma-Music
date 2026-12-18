// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

struct GuideView: View {
    let guide: GuideID

    private var definition: GuideDefinition { GuideDefinition(id: guide) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(definition.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                GuideMarkdownView(text: GuideCatalog.document(guide) ?? "")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .navigationTitle(definition.title)
        .navigationBarTitleDisplayModeInline()
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme?.lowercased() == "https" else { return .discarded }
            ExternalLinkOpener.open(url)
            return .handled
        })
    }
}

private struct GuideMarkdownView: View {
    let text: String

    var body: some View {
        let blocks = GuideBlock.parse(text)
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func blockView(_ block: GuideBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(inline(text))
                .font(level == 1 ? .title2.bold() : (level == 2 ? .title3.bold() : .headline))
                .padding(.top, level == 1 ? 0 : 4)
        case .paragraph(let text):
            Text(inline(text))
                .font(.body)
                .lineSpacing(3)
                .textSelection(.enabled)
        case .bullets(let items):
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        Text("•").font(.body.weight(.semibold)).foregroundStyle(.secondary)
                        Text(inline(item)).font(.body).lineSpacing(2).textSelection(.enabled)
                    }
                }
            }
        case .quote(let text):
            HStack(alignment: .top, spacing: 10) {
                Rectangle().fill(LumaColors.accent.opacity(0.65)).frame(width: 3)
                Text(inline(text)).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
            .padding(.vertical, 4)
        case .code(let text):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(verbatim: text)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(12)
            }
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        case .image(let alt, let url):
            if LumaURLs.isTrustedGitHubURL(url) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    case .failure:
                        Text(alt).font(.caption).foregroundStyle(.secondary)
                    default:
                        ProgressView().frame(maxWidth: .infinity).padding(.vertical, 16)
                    }
                }
            } else if !alt.isEmpty {
                Text(alt).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func inline(_ text: String) -> AttributedString {
        (try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(text)
    }
}

private enum GuideBlock {
    case heading(level: Int, text: String)
    case paragraph(String)
    case bullets([String])
    case quote(String)
    case code(String)
    case image(alt: String, url: URL)

    static func parse(_ text: String) -> [GuideBlock] {
        var blocks: [GuideBlock] = []
        var paragraph: [String] = []
        var bullets: [String] = []
        var code: [String] = []
        var inCode = false

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            blocks.append(.paragraph(paragraph.joined(separator: " ")))
            paragraph.removeAll()
        }
        func flushBullets() {
            guard !bullets.isEmpty else { return }
            blocks.append(.bullets(bullets))
            bullets.removeAll()
        }

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                if inCode {
                    blocks.append(.code(code.joined(separator: "\n")))
                    code.removeAll()
                    inCode = false
                } else {
                    flushParagraph(); flushBullets()
                    inCode = true
                }
                continue
            }
            if inCode {
                code.append(rawLine)
                continue
            }
            if line.isEmpty {
                flushParagraph(); flushBullets()
                continue
            }
            if line.hasPrefix("#") {
                flushParagraph(); flushBullets()
                let level = min(3, line.prefix(while: { $0 == "#" }).count)
                blocks.append(.heading(level: level, text: String(line.dropFirst(level)).trimmingCharacters(in: .whitespaces)))
                continue
            }
            if line.hasPrefix("- ") || line.hasPrefix("* ") {
                flushParagraph()
                bullets.append(String(line.dropFirst(2)))
                continue
            }
            if line.hasPrefix("> ") {
                flushParagraph(); flushBullets()
                blocks.append(.quote(String(line.dropFirst(2))))
                continue
            }
            if let image = imageBlock(line) {
                flushParagraph(); flushBullets()
                blocks.append(image)
                continue
            }
            flushBullets()
            paragraph.append(line)
        }
        flushParagraph(); flushBullets()
        if inCode, !code.isEmpty { blocks.append(.code(code.joined(separator: "\n"))) }
        return blocks
    }

    private static func imageBlock(_ line: String) -> GuideBlock? {
        guard line.hasPrefix("!["), let close = line.firstIndex(of: "]"),
              line.index(after: close) < line.endIndex, line[line.index(after: close)] == "(",
              line.hasSuffix(")") else { return nil }
        let alt = String(line[line.index(line.startIndex, offsetBy: 2)..<close])
        let urlStart = line.index(close, offsetBy: 2)
        let urlText = String(line[urlStart..<line.index(before: line.endIndex)])
        guard let url = URL(string: urlText) else { return nil }
        return .image(alt: alt, url: url)
    }
}
