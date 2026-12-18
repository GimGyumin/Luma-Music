// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

#if DEBUG
import Foundation
import SwiftSonic
import UIKit

/// A stand-in iPhone for checking the screens in the simulator, started with
/// `--luma-watch-demo`. Add `--luma-watch-screen` with `home`, `library`, `radio`, `nowPlaying`,
/// `options`, `album`, `artist`, `upNext`, `playlists`, `tracks` or `onWatch` to open one. `onWatch` moves playback to the watch,
/// which plays a generated tone; otherwise the system's Now Playing page shows nothing here.
@MainActor
final class DemoTransport: WatchTransport {
    var onState: ((WatchState) -> Void)?
    var onReachabilityChange: ((Bool) -> Void)?
    var onDownloadOrder: ((WatchDownloadOrder) -> Void)?
    private(set) var initialPath: [WatchRoute] = []
    private(set) var startsOnWatch = false
    private(set) var opensOptions = false

    private var index = 0
    private var isPlaying = true
    private var isFavorite = false
    private var isShuffled = false
    private var repeatMode = RepeatMode.off

    private let songs: [(title: String, artist: String)] = [
        ("Harbor Lights", "Mira Vale"), ("Paper Satellites", "Mira Vale"), ("밤의 산책", "윤슬"),
        ("Slow Meridian", "Field Notes"), ("새벽 정류장", "윤슬"), ("Cedar Room", "Field Notes")
    ]

    static func fromLaunchArguments() -> DemoTransport? {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("--luma-watch-demo") else { return nil }
        let demo = DemoTransport()
        if let flag = arguments.firstIndex(of: "--luma-watch-screen"), arguments.indices.contains(flag + 1) {
            switch arguments[flag + 1] {
            case "home": demo.initialPath = [.home]
            case "library": demo.initialPath = [.library]
            case "radio": demo.initialPath = [.browse(.radio, title: nil)]
            case "nowPlaying": demo.initialPath = [.nowPlaying]
            case "onWatch":
                demo.initialPath = [.nowPlaying]
                demo.startsOnWatch = true
            case "options":
                demo.initialPath = [.nowPlaying]
                demo.opensOptions = true
            case "album": demo.initialPath = [.album(id: "album-1")]
            case "artist": demo.initialPath = [.artist(id: "artist-1")]
            case "upNext": demo.initialPath = [.nowPlaying, .upNext]
            case "playlists": demo.initialPath = [.browse(.playlists, title: nil)]
            case "tracks": demo.initialPath = [.tracks(.playlist(id: "album-1"), title: "Late Drive")]
            default: break
            }
        } else {
            demo.isPlaying = false
        }
        return demo
    }

    func activate() {
        Task { onState?(state()) }
    }

    func send(_ request: WatchRequest) async throws -> WatchReply {
        switch request {
        case .state: break
        case .transport(let command):
            switch command {
            case .play, .playSmartShuffle: isPlaying = true
            case .pause: isPlaying = false
            case .toggleShuffle: isShuffled.toggle()
            case .cycleRepeat: repeatMode = repeatMode.next
            case .playSimilar: break
            }
        case .setFavorite(_, let wanted): isFavorite = wanted
        case .queue: return .tracks(WatchPage(elements: Array(tracks().dropFirst(index)), nextOffset: nil))
        case .playQueueItem(let row, _): index = row
        case .browse(let source, _): return .items(WatchPage(elements: items(source), nextOffset: nil))
        case .tracks: return .tracks(WatchPage(elements: tracks(), nextOffset: nil))
        case .play, .playStation: isPlaying = true
        case .artwork(let id, let pixels): return .artwork(cover(seed: id, pixels: pixels))
        case .streams: return .streams(streams())
        case .download: return .streams(downloadPage())
        case .account: return .failure(.unavailable)
        case .takeBack(_, let row, _, _):
            index = row
            isPlaying = true
        case .addToPlaylist, .star: return .done
        case .enqueue: break
        case .album(let id):
            return .album(WatchAlbumPage(id: id, title: "Harbor Lights and Other Evening Songs", artist: "Mira Vale",
                                         artistID: "artist-1", artworkID: "album-1", isFavorite: false))
        case .artist(let id):
            let albums = items(.albums)
            return .artist(WatchArtistPage(
                id: id, name: "Mira Vale", artworkID: "album-3", isFavorite: false, latest: albums[0],
                shelves: [WatchShelf(kind: .albums, items: albums, hasMore: true),
                          WatchShelf(kind: .singles, items: Array(albums.suffix(2)), hasMore: false),
                          WatchShelf(kind: .featuring, items: Array(albums.prefix(1)), hasMore: false)]))
        case .shareLink:
            guard let url = URL(string: "https://demo.invalid/share/1") else { return .failure(.unavailable) }
            return .link(url)
        }
        return .state(state())
    }

    private func state() -> WatchState {
        let song = songs[index]
        return WatchState(nowPlaying: WatchNowPlaying(
            trackID: "song-\(index)", title: song.title, artist: song.artist, album: "Harbor Lights",
            artworkID: "album-1", isPlaying: isPlaying, isLoading: false, position: 74, duration: 213,
            sampledAt: Date(), isFavorite: isFavorite, isShuffled: isShuffled, repeatMode: repeatMode,
            isLiveStream: false, output: WatchOutput(name: "AirPods 4", kind: .airPods),
            artistID: "album-1", albumID: "album-1"
        ), sentAt: Date())
    }

    private func streams() -> WatchStreamPage {
        let tone = Self.tone()
        return WatchStreamPage(
            streams: tracks().dropFirst(index).map {
                WatchStream(track: $0, album: "Harbor Lights", artworkID: "album-1", url: tone)
            },
            headers: [:], nextOffset: nil, position: 74, skippedByServer: 0, repeatMode: repeatMode)
    }

    /// The whole list, to be saved from a copy of the tone.
    private func downloadPage() -> WatchStreamPage {
        let tone = Self.tone()
        return WatchStreamPage(
            streams: tracks().map {
                WatchStream(track: $0, album: "Harbor Lights", artworkID: "album-1", url: tone, fileExtension: "wav")
            },
            headers: [:], nextOffset: nil, position: 0, skippedByServer: 0, repeatMode: .off)
    }

    /// `--luma-watch-server <url>`: no iPhone at all, so the watch answers from a server with
    /// the fixture account, as it does out of the iPhone's reach.
    static func standaloneStore() -> WatchStore? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "--luma-watch-server"), arguments.indices.contains(flag + 1),
              let url = URL(string: arguments[flag + 1]),
              case .saltedToken(let username, let token, let salt) = AuthMethod.saltedToken(
                username: "fixture", password: "fixture") else { return nil }
        let account = WatchAccount(serverURL: url, username: username, token: token, salt: salt, headers: [:])
        let store = WatchStore(transport: StandaloneTransport(phone: AbsentPhone(), account: account))
        if let screen = arguments.firstIndex(of: "--luma-watch-screen"), arguments.indices.contains(screen + 1) {
            switch arguments[screen + 1] {
            case "home": store.path = [.home]
            case "library": store.path = [.library]
            case "albums": store.path = [.library, .browse(.albums, title: nil)]
            case "downloads": store.path = [.downloads]
            case "saveAlbum", "playSaved":
                let album = WatchCollection.album(id: "album")
                let plays = arguments[screen + 1] == "playSaved"
                store.path = [.downloads]
                Task {
                    await store.downloads.save(album, title: "Fixture Album", artworkID: nil)
                    guard plays else { return }
                    for _ in 0..<50 where !store.downloads.isComplete(album) {
                        try? await Task.sleep(for: .milliseconds(200))
                    }
                    store.playSaved(album)
                }
            default: break
            }
        }
        return store
    }

    /// Four minutes of a quiet tone, written once to a temporary WAV file.
    private static func tone() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("luma-watch-demo.wav")
        guard !FileManager.default.fileExists(atPath: url.path) else { return url }
        let rate: UInt32 = 8_000
        let count = Int(rate) * 240
        var data = Data()
        func append<Value: FixedWidthInteger>(_ value: Value) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: Array("RIFF".utf8))
        append(UInt32(36 + count * 2))
        data.append(contentsOf: Array("WAVEfmt ".utf8))
        append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(rate); append(rate * 2); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8))
        append(UInt32(count * 2))
        for sample in 0..<count { append(Int16(sin(Double(sample) * 2 * .pi * 220 / Double(rate)) * 2_000)) }
        try? data.write(to: url)
        return url
    }

    private func tracks() -> [WatchTrack] {
        songs.enumerated().map {
            WatchTrack(trackID: "song-\($0.offset)", index: $0.offset, title: $0.element.title,
                       artist: $0.element.artist, duration: 213, artworkID: "album-\($0.offset + 1)")
        }
    }

    private func items(_ source: WatchBrowseSource) -> [WatchItem] {
        let names: [String]
        let kind: WatchItem.Kind
        switch source {
        case .playlists: (names, kind) = (["Late Drive", "집중할 때", "Sunday Morning"], .playlist)
        case .artists, .similarArtists: (names, kind) = (["Field Notes", "Mira Vale", "윤슬"], .artist)
        case .recentAlbums, .recentlyPlayed, .albums, .artistShelf, .suggestions:
            (names, kind) = (["Harbor Lights", "Cedar Room", "새벽 정류장", "Slow Meridian"], .album)
        case .radio: (names, kind) = (["Night Waves FM", "동네 라디오"], .station)
        case .search(let query): (names, kind) = ([query], .album)
        }
        return names.enumerated().map {
            WatchItem(id: "album-\($0.offset + 1)", kind: kind, title: $0.element,
                      subtitle: kind == .album ? "Mira Vale" : nil,
                      artworkID: kind == .station || $0.offset == 1 ? nil : "album-\($0.offset + 1)",
                      year: kind == .album ? 2026 - $0.offset : nil)
        }
    }

    /// A drawn gradient, so the screens have colour without any real artwork.
    private func cover(seed: String, pixels: Int) -> Data {
        let hue = CGFloat(seed.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 10) / 10
        let side = max(pixels, 1)
        guard let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return Data() }
        for row in 0..<side {
            let fraction = CGFloat(row) / CGFloat(side)
            let color = UIColor(hue: (hue + fraction * 0.2).truncatingRemainder(dividingBy: 1),
                                saturation: 0.65, brightness: 0.45 + fraction * 0.45, alpha: 1)
            context.setFillColor(color.cgColor)
            context.fill(CGRect(x: 0, y: row, width: side, height: 1))
        }
        guard let image = context.makeImage() else { return Data() }
        return UIImage(cgImage: image).jpegData(compressionQuality: 0.8) ?? Data()
    }
}
/// Out of reach, always.
@MainActor
private final class AbsentPhone: WatchTransport {
    var onState: ((WatchState) -> Void)?
    var onReachabilityChange: ((Bool) -> Void)?
    var onDownloadOrder: ((WatchDownloadOrder) -> Void)?
    func activate() {}
    func send(_ request: WatchRequest) async throws -> WatchReply { throw WatchUnreachableError() }
}
#endif
