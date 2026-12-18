// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AVFoundation
import CoreGraphics
import Testing
@testable import Luma

@Suite("Immersive artwork asset")
struct ImmersiveArtworkVideoTests {
    @Test func fragmentedPlaylistKeepsInitializationAndSegmentRangesInOrder() throws {
        let base = try #require(URL(string: "https://mvod.itunes.apple.com/art/media.m3u8"))
        let manifest = """
        #EXTM3U
        #EXT-X-MAP:URI="init.mp4"
        #EXTINF:2,
        #EXT-X-BYTERANGE:12@24
        part.m4s
        #EXTINF:2,
        #EXT-X-BYTERANGE:9
        part.m4s
        #EXTINF:2,
        last.m4s
        #EXT-X-ENDLIST
        """
        let parsed = try #require(MotionArtworkPlaylist.media(manifest, relativeTo: base))
        #expect(parsed.parts.map { $0.url.lastPathComponent } == ["init.mp4", "part.m4s", "part.m4s", "last.m4s"])
        #expect(parsed.parts.map(\.bytes) == [nil, 24..<36, 36..<45, nil])
        #expect(parsed.singleMovie == nil)
        #expect(MotionArtworkPlaylist.media(manifest.replacingOccurrences(of: "last.m4s", with:
            "https://example.net/last.m4s"), relativeTo: base) == nil)
        #expect(MotionArtworkPlaylist.media(manifest.replacingOccurrences(of: "12@24", with: "12"),
            relativeTo: base) == nil)
    }

    @Test func masterManifestIgnoresUnauthorizedAndOversizedVariants() throws {
        let base = try #require(URL(string: "https://mvod.itunes.apple.com/art/master.m3u8"))
        let manifest = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=2400000,RESOLUTION=1080x1440,CODECS="avc1.123,mp4a.123"
        medium.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=2600000,RESOLUTION=1080x1440
        large.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=2400000,RESOLUTION=720x960
        https://example.net/other.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=480x640
        small.m3u8
        """
        let variants = MotionArtworkPlaylist.variants(manifest, relativeTo: base)
        #expect(variants.map { $0.url.lastPathComponent } == ["medium.m3u8", "small.m3u8"])
    }

    @Test func preferredVariantKeepsResolutionAndTakesCheapestTransport() throws {
        // HEVC and H.264 copies of one frame: the display cannot tell them apart, so the
        // cheaper transport wins. A resolution the artwork view cannot use is never chosen.
        let base = try #require(URL(string: "https://mvod.itunes.apple.com/art/master.m3u8"))
        let manifest = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=2400000,RESOLUTION=1080x1440,CODECS="avc1.4d401f"
        avc1080.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=1200000,RESOLUTION=1080x1440,CODECS="hvc1.1.6.L93"
        hevc1080.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=600000,RESOLUTION=540x720
        small.m3u8
        """
        let variants = MotionArtworkPlaylist.variants(manifest, relativeTo: base)
        #expect(MotionArtworkPlaylist.preferredVariant(variants, aspectRatio: 0.75)?.url.lastPathComponent == "hevc1080.m3u8")
        #expect(MotionArtworkPlaylist.preferredVariant(variants, aspectRatio: 1.0) == nil)
        #expect(MotionArtworkPlaylist.preferredVariant([], aspectRatio: nil) == nil)
    }

    @Test func preferredVariantSkipsARenditionBelowTheBitrateFloor() throws {
        // A 1080x1440 listing at 700 kbps is about 0.45 bit per pixel per second: not the same
        // frame in a cheaper codec, but a visibly rougher one. The 2.4 Mbps copy wins.
        let base = try #require(URL(string: "https://mvod.itunes.apple.com/art/master.m3u8"))
        let manifest = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=700000,RESOLUTION=1080x1440,CODECS="hvc1.1.6.L93"
        starved1080.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=2400000,RESOLUTION=1080x1440,CODECS="avc1.4d401f"
        avc1080.m3u8
        """
        let variants = MotionArtworkPlaylist.variants(manifest, relativeTo: base)
        #expect(MotionArtworkPlaylist.preferredVariant(variants, aspectRatio: 0.75)?.url.lastPathComponent == "avc1080.m3u8")
    }

    @Test func byteRangePlaylistMustDescribeOneCompleteUnencryptedMovie() throws {
        guard #available(iOS 26.0, macOS 26.0, *) else { return }
        let playlistURL = try #require(URL(string: "https://mvod.itunes.apple.com/art/cover.m3u8"))
        let media = """
        #EXTM3U
        #EXT-X-MAP:URI="cover.mp4",BYTERANGE="800@0"
        #EXTINF:4,
        #EXT-X-BYTERANGE:4000@800
        cover.mp4
        #EXTINF:3,
        #EXT-X-BYTERANGE:3000@4800
        cover.mp4
        #EXT-X-ENDLIST
        """
        func movie(_ text: String) -> URL? { LockScreenMotionFile.singleMovie(in: text, relativeTo: playlistURL) }
        #expect(movie(media)?.absoluteString == "https://mvod.itunes.apple.com/art/cover.mp4")
        #expect(movie(media.replacingOccurrences(of: "cover.mp4\n#EXT-X-ENDLIST", with: "part2.mp4\n#EXT-X-ENDLIST")) == nil)
        #expect(movie(media.replacingOccurrences(of: "#EXT-X-ENDLIST", with: "")) == nil)
        #expect(movie(media.replacingOccurrences(of: "#EXT-X-ENDLIST", with: "#EXT-X-KEY:METHOD=AES-128\n#EXT-X-ENDLIST")) == nil)
    }

    @Test func tallAssetIsLocalDecodableAndReused() async throws {
        let context = try #require(CGContext(data: nil, width: 600, height: 800,
            bitsPerComponent: 8, bytesPerRow: 2400, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 600, height: 800))
        let source = try #require(context.makeImage())
        let video = StillArtworkVideo(image: source)
        let url = try #require(await video.fileURL())
        #expect(url.isFileURL)
        #expect(await video.fileURL() == url)
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try #require(tracks.first)
        #expect(try await track.load(.naturalSize) == CGSize(width: 600, height: 800))
        #expect(try await asset.load(.duration).seconds == 2)
        let generator = AVAssetImageGenerator(asset: asset)
        let frame = try await generator.image(at: .zero).image
        #expect(frame.width == 600 && frame.height == 800)
        // Keep the asset owner alive until decoding finishes: the system callbacks
        // retain the same owner for the lifetime of published artwork.
        #expect(await video.fileURL() == url)
    }
}
