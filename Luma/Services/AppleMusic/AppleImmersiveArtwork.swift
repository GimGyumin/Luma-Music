// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import Foundation

/// A static image advertised by an Apple Music public storefront page.
nonisolated struct AppleArtworkFrame: Codable, Equatable, Sendable {
    let template: String
    let width: Int
    let height: Int
    let background: AppleArtworkColor?
    let textColors: [AppleArtworkColor]
    let hasP3: Bool
    // Older cache entries stored only the present colors. The positional form
    // preserves the title, artist, metadata and detail roles when a value is absent.
    var textColorsByRole: [AppleArtworkColor?]? = nil
    var textGradient: [String]? = nil

    var aspectRatio: CGFloat { height > 0 ? CGFloat(width) / CGFloat(height) : 1 }
    var orderedTextColors: [AppleArtworkColor?] { textColorsByRole ?? textColors.map(Optional.some) }
}

nonisolated struct AppleArtworkColor: Codable, Equatable, Sendable {
    let red: Double
    let green: Double
    let blue: Double

    /// Accepts the forms Apple's public pages and API artwork objects use: `#RRGGBB`, the bare
    /// `RRGGBB` the serialized page data carries, `#AARRGGBB`, and the `#abc` shorthand. A value
    /// written as `rgb(r, g, b)` is read too, so a hand-edited page or a cached entry in that form
    /// still yields a background colour instead of silently losing the artwork's palette.
    init?(hex: String) {
        let trimmed = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if let open = trimmed.firstIndex(of: "("), trimmed.hasSuffix(")") {
            let body = trimmed[trimmed.index(after: open)..<trimmed.index(before: trimmed.endIndex)]
            let parts = body.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "/" })
                .compactMap { Double($0) }
            guard parts.count >= 3, parts[0] >= 0, parts[0] <= 255,
                  parts[1] >= 0, parts[1] <= 255, parts[2] >= 0, parts[2] <= 255 else { return nil }
            red = parts[0] / 255
            green = parts[1] / 255
            blue = parts[2] / 255
            return
        }
        let value = trimmed.hasPrefix("#") ? trimmed.dropFirst() : Substring(trimmed)
        guard value.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }),
              let raw = UInt64(value, radix: 16) else { return nil }
        switch value.count {
        case 3:
            // #abc → #aabbcc
            red = Double(((raw >> 8) & 0xF) * 17) / 255
            green = Double(((raw >> 4) & 0xF) * 17) / 255
            blue = Double((raw & 0xF) * 17) / 255
        case 6, 8:
            let shift = value.count == 8 ? 8 : 0
            red = Double((raw >> (16 + shift)) & 0xFF) / 255
            green = Double((raw >> (8 + shift)) & 0xFF) / 255
            blue = Double((raw >> shift) & 0xFF) / 255
        default:
            return nil
        }
    }
}

nonisolated enum AppleArtworkKind: String, Codable, CaseIterable, Sendable {
    case albumStandard, albumContainer, albumSquare, albumTall, albumStaticTall
    case artistStandard, artistSquare, artistWide, artistFullscreen, artistColorBackdrop

    var isAlbumTall: Bool { self == .albumTall || self == .albumStaticTall }

    static func albumHeroOrder(force: Bool) -> [Self] {
        force ? [.albumTall, .albumStaticTall, .albumSquare] : [.albumTall, .albumStaticTall]
    }

    /// The artist backdrop uses the catalog portrait. Motion-specific posters belong to a video view.
    static let artistBackdropOrder: [Self] = [.artistStandard]
}

nonisolated struct AppleArtworkResource: Codable, Equatable, Sendable {
    let kind: AppleArtworkKind
    let catalogID: String
    let storefront: String
    let frame: AppleArtworkFrame
    let cropStyle: String?
    let metadataFetchedAt: Date
}

nonisolated struct MotionArtworkCatalogID: Codable, Equatable, Hashable, Sendable {
    let storefront: String
    let id: String
}

nonisolated struct MotionArtworkSelection: Equatable, Sendable {
    static let autoplayKey = "luma.visuals.motionArtworkAutoplay"

    let catalog: MotionArtworkCatalogID
    let isArtist: Bool
    let order: [AppleArtworkKind]

    static func album(_ catalog: MotionArtworkCatalogID, immersive: Bool) -> Self {
        .init(catalog: catalog, isArtist: false, order: immersive ? [.albumTall, .albumSquare] : [.albumSquare])
    }

    static func artist(_ catalog: MotionArtworkCatalogID, wide: Bool) -> Self {
        .init(catalog: catalog, isArtist: true,
              order: wide ? [.artistWide, .artistFullscreen, .artistSquare]
                          : [.artistFullscreen, .artistWide, .artistSquare])
    }
}

nonisolated struct AppleArtworkCatalogEntry: Codable, Equatable, Sendable {
    enum MotionFormat: String, Codable, Sendable {
        case hls, progressive

        init?(url: URL) {
            guard url.scheme == "https", url.user == nil,
                  url.password == nil, url.port == nil, url.host == "mvod.itunes.apple.com" else { return nil }
            switch url.pathExtension.lowercased() {
            case "m3u8": self = .hls
            case "mp4", "m4v", "mov": self = .progressive
            default: return nil
            }
        }
    }

    struct ChartTrack: Codable, Equatable, Sendable {
        let title: String
        let album: String
        let durationMS: Int
        let position: Int
        var url: URL? = nil
        var year: Int? = nil
        var artwork: URL? = nil
    }

    enum ArtistShelf: String, Codable, CaseIterable, Sendable {
        case essentials = "Essentials"
        case albums = "Albums"
        case singles = "ArtistSingles"
        case videos = "MusicVideos"
        case playlists = "ArtistPlaylists"
        case compilations = "CompilationAlbums"
        case featuring = "AppearsOn"

        var contentKind: String {
            switch self {
            case .videos: "musicVideo"
            case .playlists: "playlist"
            default: "album"
            }
        }
    }

    struct ArtistCatalogItem: Codable, Equatable, Identifiable, Sendable {
        let id: String
        let title: String
        let subtitle: String?
        let year: Int?
        let url: URL
        let artwork: URL?
        var headline: String? = nil
    }
    var resources: [AppleArtworkKind: AppleArtworkResource]
    var editorialNotes: String?
    var chartTracks: [ChartTrack]?
    var artistShelves: [ArtistShelf: [ArtistCatalogItem]]?
    var artistLatestRelease: ArtistCatalogItem?
    var motionFormats: [AppleArtworkKind: MotionFormat]?
    var catalogIdentity: MotionArtworkCatalogID?
    var motionURLs: [AppleArtworkKind: URL] = [:]

    private enum CodingKeys: String, CodingKey {
        case resources, editorialNotes, chartTracks, artistShelves, artistLatestRelease, motionFormats, catalogIdentity
    }

    var motionCatalog: MotionArtworkCatalogID? {
        catalogIdentity ?? resources.values.first.map { .init(storefront: $0.storefront, id: $0.catalogID) }
    }

    subscript(kind: AppleArtworkKind) -> AppleArtworkResource? { resources[kind] }

    /// Retain metadata omitted by a later response for the same storefront release.
    mutating func retainAlbumMetadata(from cached: Self) {
        guard let id = motionCatalog, id == cached.motionCatalog else { return }
        if editorialNotes?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
            editorialNotes = cached.editorialNotes
        }
        for (kind, resource) in cached.resources where resource.frame.background != nil {
            if resources[kind]?.frame.background == nil { resources[kind] = resource }
        }
    }

    /// The rendered shape controls the search order, even when the preferred image could not load.
    func albumThemeResource(displayed: AppleArtworkResource?) -> AppleArtworkResource? {
        let kinds: [AppleArtworkKind] = displayed?.kind.isAlbumTall == true
            ? [.albumTall, .albumStaticTall, .albumSquare, .albumContainer, .albumStandard]
            : [.albumSquare, .albumContainer, .albumStandard, .albumTall, .albumStaticTall]
        for kind in kinds {
            guard let candidate = displayed?.kind == kind && displayed?.frame.background != nil ? displayed : self[kind],
                  candidate.frame.background != nil,
                  displayed == nil || candidate.catalogID == displayed?.catalogID,
                  kind != .albumContainer || (0.95...1.05).contains(candidate.frame.aspectRatio) else { continue }
            return candidate
        }
        return nil
    }
}

nonisolated struct AppleArtworkTarget: Sendable {
    let width: Int
    let height: Int

    init(displayWidth: CGFloat, displayHeight: CGFloat, scale: CGFloat) {
        let safeScale = max(1, min(scale, 3))
        width = max(1, Int((displayWidth * safeScale).rounded(.up)))
        height = max(1, Int((displayHeight * safeScale).rounded(.up)))
    }
}

enum AppleArtworkURLError: Error, Equatable {
    case invalidTemplate
    case untrustedHost
    case invalidDimensions
}

nonisolated enum AppleArtworkURLBuilder {
    static func isImageURL(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
              let host = url.host?.lowercased(), host.hasSuffix(".mzstatic.com") else { return false }
        return url.path.hasPrefix("/image/") && ["jpeg", "jpg", "png", "webp"].contains(url.pathExtension.lowercased())
    }

    static func imageIdentity(from reference: String) -> String {
        guard var parts = URLComponents(string: reference) else { return reference }
        let signingFields: Set<String> = ["token", "sig", "signature", "expires", "exp", "policy", "key-pair-id", "hdnts"]
        let query = parts.queryItems?.filter {
            let name = $0.name.lowercased()
            return !signingFields.contains(name) && !name.hasPrefix("x-amz-")
        } ?? []
        parts.queryItems = query.isEmpty ? nil : query
        return parts.percentEncodedPath + (parts.percentEncodedQuery.map { "?" + $0 } ?? "")
    }

    /// Apple's crop codes are one or two ASCII letters (`bb`, `cc`, `sr`, `va`).
    private static func cropCode(_ raw: String?) -> String {
        guard let raw, (1...2).contains(raw.count),
              raw.allSatisfy({ $0.isASCII && $0.isLetter }) else { return "bb" }
        return raw
    }

    /// Builds a resized CDN URL from Apple's `{w}`/`{h}`/`{c}`/`{f}` template.
    /// The returned request never exceeds the source dimensions and never leaves HTTPS Apple hosts.
    static func url(for frame: AppleArtworkFrame, target: AppleArtworkTarget,
                    cropStyle: String?) throws -> URL {
        guard frame.width > 0, frame.height > 0, target.width > 0, target.height > 0 else {
            throw AppleArtworkURLError.invalidDimensions
        }
        let scale = min(1, Double(target.width) / Double(frame.width), Double(target.height) / Double(frame.height))
        let width = max(1, Int((Double(frame.width) * scale).rounded()))
        let height = max(1, Int((Double(frame.height) * scale).rounded()))
        var value = frame.template
            .replacingOccurrences(of: "{w}", with: String(width))
            .replacingOccurrences(of: "{h}", with: String(height))
            .replacingOccurrences(of: "{f}", with: "jpg")
        if value.contains("{c}") {
            // Apple's artwork templates carry the crop code as `{c}`. The plain album form of the
            // same CDN URL is `{w}x{h}bb.{f}`, so `bb` is the code to use when a page omits
            // cropStyle — dropping the artwork entirely is not the better answer.
            value = value.replacingOccurrences(of: "{c}", with: Self.cropCode(cropStyle))
        }
        guard !value.contains("{"), !value.contains("}"), let url = URL(string: value) else {
            throw AppleArtworkURLError.invalidTemplate
        }
        guard isImageURL(url) else { throw AppleArtworkURLError.untrustedHost }
        return url
    }
}

/// Parses the `<script id="serialized-server-data">` JSON embedded in Apple Music's public
/// album and artist pages. It never scans unrelated HTML for image strings.
nonisolated enum AppleMusicArtworkParser {
    enum ParseError: Error, Equatable {
        case missingSerializedJSON
        case invalidJSON
        case resourceNotFound
    }

    static func serializedJSON(fromHTML html: String) throws -> Data {
        guard let marker = html.range(of: "id=\"serialized-server-data\"") else {
            throw ParseError.missingSerializedJSON
        }
        guard let start = html.range(of: ">", range: marker.upperBound..<html.endIndex),
              let end = html.range(of: "</script>", range: start.upperBound..<html.endIndex) else {
            throw ParseError.missingSerializedJSON
        }
        return Data(html[start.upperBound..<end.lowerBound].utf8)
    }

    static func album(fromHTML html: String, expectedID: String, storefront: String = "us",
                      now: Date = .now) throws -> AppleArtworkCatalogEntry {
        try catalog(fromHTML: html, expectedID: expectedID, storefront: storefront, kind: "album", now: now, fields: [
            (.albumStandard, "artwork", []),
            (.albumContainer, "containerArtwork", []),
            (.albumSquare, "videoArtwork", ["motionDetailSquare", "motionSquareVideo1x1"]),
            (.albumTall, "tallVideoArtwork", ["motionDetailTall", "motionTallVideo3x4"]),
            (.albumStaticTall, "tallArtwork", []),
        ])
    }

    static func artist(fromHTML html: String, expectedID: String, storefront: String = "us",
                       now: Date = .now) throws -> AppleArtworkCatalogEntry {
        try catalog(fromHTML: html, expectedID: expectedID, storefront: storefront, kind: "artist", now: now, fields: [
            (.artistStandard, "artwork", []),
            (.artistSquare, "videoArtwork", ["motionArtistSquare1x1"]),
            (.artistWide, "wideVideoArtwork", ["motionArtistWide16x9"]),
            (.artistFullscreen, "wideVideoArtwork", ["motionArtistFullscreen16x9"]),
            (.artistColorBackdrop, "colorBackdropArtwork", []),
        ])
    }

    private static func catalog(
        fromHTML html: String, expectedID: String, storefront: String, kind: String, now: Date,
        fields: [(AppleArtworkKind, String, [String])]
    ) throws -> AppleArtworkCatalogEntry {
        let sections = try pageSections(fromHTML: html, expectedID: expectedID, kind: kind)
        guard let object = (sections.first?["items"] as? [[String: Any]])?.first else { throw ParseError.resourceNotFound }
        var resources: [AppleArtworkKind: AppleArtworkResource] = [:]
        var motionFormats: [AppleArtworkKind: AppleArtworkCatalogEntry.MotionFormat] = [:]
        var motionURLs: [AppleArtworkKind: URL] = [:]
        for (kind, field, motionKeys) in fields {
            guard resources[kind] == nil, let outer = object[field] as? [String: Any],
                  let dictionary = outer["dictionary"] as? [String: Any] else { continue }
            let data: [String: Any]?
            if motionKeys.isEmpty {
                data = dictionary
            } else {
                let descriptors = motionKeys.compactMap { dictionary[$0] as? [String: Any] }
                data = descriptors.lazy.compactMap { $0["previewFrame"] as? [String: Any] }.first
                for descriptor in descriptors {
                    guard let video = descriptor["video"] as? String, let url = URL(string: video),
                          let format = AppleArtworkCatalogEntry.MotionFormat(url: url) else { continue }
                    motionFormats[kind] = format
                    motionURLs[kind] = url
                    break
                }
            }
            guard let data, let frame = frame(from: data) else { continue }
            if kind.isAlbumTall, frame.aspectRatio >= 0.95 { continue }
            let crop = outer["cropStyle"] as? String
            guard (try? AppleArtworkURLBuilder.url(for: frame, target: .init(displayWidth: 100,
                                                                           displayHeight: 100, scale: 1),
                                                   cropStyle: crop)) != nil else { continue }
            resources[kind] = AppleArtworkResource(kind: kind, catalogID: expectedID, storefront: storefront,
                                                   frame: frame, cropStyle: crop, metadataFetchedAt: now)
        }
        var entry = AppleArtworkCatalogEntry(resources: resources,
                                            motionFormats: motionFormats.isEmpty ? nil : motionFormats,
                                            catalogIdentity: .init(storefront: storefront, id: expectedID),
                                            motionURLs: motionURLs)
        if kind == "album", let modal = object["modalPresentationDescriptor"] as? [String: Any] {
            entry.editorialNotes = modal["paragraphText"] as? String
        }
        if kind == "artist" { parseArtistShelves(sections, id: expectedID, into: &entry) }
        return entry
    }

    /// Album and track names from a public album page requested in one language.
    static func localizedRelease(fromHTML html: String, expectedID: String) throws -> AppleLocalizedRelease {
        let sections = try pageSections(fromHTML: html, expectedID: expectedID, kind: "album")
        let header = (sections.first?["items"] as? [[String: Any]])?.first
        let tracks = sections
            .filter { ($0["id"] as? String)?.hasPrefix("track-list -") == true }
            .flatMap { $0["items"] as? [[String: Any]] ?? [] }
            .compactMap { item -> AppleLocalizedRelease.Track? in
                guard let title = item["title"] as? String, !title.isEmpty,
                      let number = (item["trackNumber"] as? NSNumber)?.intValue,
                      let milliseconds = (item["duration"] as? NSNumber)?.doubleValue else { return nil }
                return .init(disc: (item["discNumber"] as? NSNumber)?.intValue ?? 1, number: number,
                             title: title, duration: milliseconds / 1_000, artist: item["artistName"] as? String)
            }
        guard !tracks.isEmpty else { throw ParseError.resourceNotFound }
        let credits = (header?["subtitleLinks"] as? [[String: Any]])?.compactMap { $0["title"] as? String } ?? []
        return .init(title: header?["title"] as? String, artist: credits.count == 1 ? credits.first : nil, tracks: tracks)
    }

    private static func parseArtistShelves(_ sections: [[String: Any]], id: String,
                                           into entry: inout AppleArtworkCatalogEntry) {
        let prefix = "artists_\(id)_default.marker."
        var shelves: [AppleArtworkCatalogEntry.ArtistShelf: [AppleArtworkCatalogEntry.ArtistCatalogItem]] = [:]
        for section in sections {
            guard let items = section["items"] as? [[String: Any]] else { continue }
            let sectionID = section["id"] as? String ?? ""
            if sectionID.hasPrefix(prefix),
               let marker = sectionID.dropFirst(prefix.count).split(separator: "-").first,
               let shelf = AppleArtworkCatalogEntry.ArtistShelf(rawValue: String(marker)) {
                shelves[shelf] = items.compactMap {
                    artistItem($0["squareLockup"] as? [String: Any] ?? $0, kind: shelf.contentKind)
                }
            }
            for item in items {
                let header = item["tracksHeader"] as? [String: Any]
                let link = header?["titleLink"] as? [String: Any]
                let url = link?["url"] as? String
                guard sectionID.hasPrefix(prefix + "shelfgroup.FeaturedContent.TopSongs-")
                      || url?.contains(prefix + "TopSongs") == true else { continue }
                guard let tracks = item["tracks"] as? [[String: Any]] else { continue }
                entry.chartTracks = tracks.enumerated().compactMap { position, track in
                    guard let title = track["title"] as? String, let duration = track["duration"] as? Int,
                          duration > 0, let line = firstTitle(in: track, key: "subtitleLinks") else { return nil }
                    let parts = line.split(separator: "·")
                    let year = parts.last.flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    let album = year == nil ? line : parts.dropLast().joined(separator: "·")
                    return .init(title: title, album: album.trimmingCharacters(in: .whitespacesAndNewlines),
                                 durationMS: duration, position: position + 1,
                                 url: itemURL(track, kind: "song")?.url, year: year,
                                 artwork: tileArtwork(track, width: 180))
                }
                if let release = item["featuredContent"] as? [String: Any] {
                    entry.artistLatestRelease = artistItem(release, kind: "album")
                }
            }
        }
        entry.artistShelves = shelves
    }

    private static func artistItem(_ item: [String: Any], kind: String) -> AppleArtworkCatalogEntry.ArtistCatalogItem? {
        let detail = item["detailText"] as? [String: Any]
        guard let link = itemURL(item, kind: kind),
              let title = firstTitle(in: item, key: "titleLinks") ?? detail?["title"] as? String,
              !title.isEmpty else { return nil }
        let subtitle = firstTitle(in: item, key: "subtitleLinks")
        return .init(id: link.id, title: title, subtitle: detail?["subtitle"] as? String ?? subtitle,
                     year: subtitle.flatMap(Int.init), url: link.url, artwork: tileArtwork(item, width: 540),
                     headline: detail?["headline"] as? String)
    }

    private static func firstTitle(in item: [String: Any], key: String) -> String? {
        (item[key] as? [[String: Any]])?.first?["title"] as? String
    }

    private static func itemURL(_ item: [String: Any], kind: String) -> (id: String, url: URL)? {
        guard let id = item["id"] as? String,
              let descriptor = item["contentDescriptor"] as? [String: Any],
              let identity = descriptor["identifiers"] as? [String: Any],
              String(describing: identity["storeAdamID"] ?? "") == id, descriptor["kind"] as? String == kind,
              let value = descriptor["url"] as? String, let url = URL(string: value),
              url.scheme == "https", url.host == "music.apple.com", url.user == nil,
              url.password == nil, url.port == nil else { return nil }
        return (id, url)
    }

    private static func tileArtwork(_ item: [String: Any], width: CGFloat) -> URL? {
        guard let artwork = item["artwork"] as? [String: Any],
              let dictionary = artwork["dictionary"] as? [String: Any],
              let frame = frame(from: dictionary) else { return nil }
        return try? AppleArtworkURLBuilder.url(for: frame,
            target: .init(displayWidth: width, displayHeight: width / frame.aspectRatio, scale: 1),
            cropStyle: artwork["cropStyle"] as? String)
    }

    private static func pageSections(fromHTML html: String, expectedID: String, kind: String) throws -> [[String: Any]] {
        let data = try serializedJSON(fromHTML: html)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pages = root["data"] as? [[String: Any]] else {
            throw ParseError.invalidJSON
        }
        for page in pages {
            guard let intent = page["intent"] as? [String: Any],
                  let descriptor = intent["contentDescriptor"] as? [String: Any],
                  let identifiers = descriptor["identifiers"] as? [String: Any],
                  String(describing: identifiers["storeAdamID"] ?? "") == expectedID,
                  (descriptor["kind"] as? String)?.lowercased() == kind,
                  let content = page["data"] as? [String: Any] else { continue }
            if let sections = content["sections"] as? [[String: Any]] { return sections }
        }
        throw ParseError.resourceNotFound
    }

    private static func frame(from preview: [String: Any]) -> AppleArtworkFrame? {
        guard let template = preview["url"] as? String,
              let width = (preview["width"] as? NSNumber)?.intValue,
              let height = (preview["height"] as? NSNumber)?.intValue,
              width > 0, height > 0 else { return nil }
        let colors: [AppleArtworkColor?] = (1...4).map { index in
            guard let hex = preview["textColor\(index)"] as? String else { return nil }
            return AppleArtworkColor(hex: hex)
        }
        return AppleArtworkFrame(
            template: template,
            width: width,
            height: height,
            background: (preview["bgColor"] as? String).flatMap(AppleArtworkColor.init(hex:)),
            textColors: colors.compactMap { $0 },
            hasP3: (preview["hasP3"] as? Bool) ?? false,
            textColorsByRole: colors,
            textGradient: (preview["textGradient"] as? [String]) ?? (preview["textGradient"] as? String).map { [$0] }
        )
    }
}
