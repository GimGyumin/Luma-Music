// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.

import Foundation
import Testing
import SwiftSonic
import AudioStreaming
@testable import Luma

@Suite("High Efficiency HE-AAC negotiation")
struct HighEfficiencyAACPolicyTests {
    private func decision(codec: String = "aac", profile: String?, bitRate: Int? = 64_000,
                          canDirectPlay: Bool = false, canTranscode: Bool = true,
                          params: String? = "p") throws -> SwiftSonicClient.TranscodeDecision {
        var stream = "\"protocol\":\"http\",\"container\":\"mp4\",\"codec\":\"\(codec)\",\"audioChannels\":2"
        if let profile { stream += ",\"audioProfile\":\"\(profile)\"" }
        if let bitRate { stream += ",\"audioBitrate\":\(bitRate)" }
        let json = """
        {"canDirectPlay":\(canDirectPlay),"canTranscode":\(canTranscode),\
        \(params.map { "\"transcodeParams\":\"\($0)\"," } ?? "")"transcodeStream":{\(stream)}}
        """
        return try JSONDecoder().decode(SwiftSonicClient.TranscodeDecision.self, from: Data(json.utf8))
    }

    @Test func acceptsOnlyAStatedHEAACWithinSixtyFourKbps() throws {
        #expect(HighEfficiencyAACPolicy.accepts(try decision(profile: "HE-AAC")))
        #expect(HighEfficiencyAACPolicy.accepts(try decision(profile: "aac_he_v2", bitRate: 32_000)))
        #expect(HighEfficiencyAACPolicy.accepts(try decision(profile: "HE-AACv2")))
        // The stock FFmpeg `aac` encoder is LC only: the server says so, Luma keeps AAC 128.
        #expect(!HighEfficiencyAACPolicy.accepts(try decision(profile: "LC")))
        #expect(!HighEfficiencyAACPolicy.accepts(try decision(profile: nil)))
        // xHE-AAC is not backward compatible and Luma's engine does not decode it.
        #expect(!HighEfficiencyAACPolicy.accepts(try decision(profile: "xHE-AAC")))
        // HLS spec 2.4: no HE-AAC above 64 kbps.
        #expect(!HighEfficiencyAACPolicy.accepts(try decision(profile: "HE-AAC", bitRate: 96_000)))
        #expect(!HighEfficiencyAACPolicy.accepts(try decision(codec: "mp3", profile: "HE-AAC")))
        #expect(!HighEfficiencyAACPolicy.accepts(try decision(profile: "HE-AAC", params: nil)))
    }

    @Test func remembersOnlyWhatTheAnswerSaysAboutTheServer() throws {
        #expect(HighEfficiencyAACPolicy.learnedSupport(from: try decision(profile: "HE-AAC")) == true)
        #expect(HighEfficiencyAACPolicy.learnedSupport(from: try decision(profile: "LC")) == false)
        // A direct-play verdict is about this song, not the server's encoder.
        #expect(HighEfficiencyAACPolicy.learnedSupport(from: try decision(profile: nil, canDirectPlay: true)) == nil)
    }

    @Test func asksOnlyForTheUsersHighEfficiencyChoice() {
        let flac = DisplayableSong(id: "s", title: "T", audioFormat: "flac", bitRate: 900, bitDepth: 16,
                                   samplingRate: 44_100, channelCount: 2)
        let small = DisplayableSong(id: "s", title: "T", audioFormat: "aac", bitRate: 64,
                                    samplingRate: 44_100, channelCount: 2)
        #expect(HighEfficiencyAACPolicy.shouldNegotiate(configured: .aac128, requested: .aac128, song: flac))
        #expect(!HighEfficiencyAACPolicy.shouldNegotiate(configured: .aac256, requested: .aac128, song: flac))
        #expect(!HighEfficiencyAACPolicy.shouldNegotiate(configured: .aac128, requested: .aac128, song: small))
        #expect(HighEfficiencyAACPolicy.bitRateBitsPerSecond == 64_000)
    }

    @Test func deliveredSongDescribesTheLossyStream() {
        let flac = DisplayableSong(id: "s", title: "T", audioFormat: "flac", bitRate: 900, bitDepth: 24,
                                   samplingRate: 48_000, channelCount: 2)
        let delivered = flac.deliveredAsLossy(codec: "aac", bitRateKbps: 64, sampleRate: 44_100)
        #expect(delivered.audioFormat == "aac" && delivered.bitRate == 64)
        #expect(delivered.bitDepth == nil && delivered.samplingRate == 44_100)
        let url = URL(string: "https://music.example.com/rest/getTranscodeStream.view?mediaId=s&transcodeParams=p")!
        #expect(AudioQualityClassifier.isLossyTranscodeStream(.stream(url, customHeaders: [:], playbackSong: delivered)))
        let lossless = flac.convertedToCDLossless(deliveredFormat: "flac", deliveredSampleRate: 48_000)
        #expect(!AudioQualityClassifier.isLossyTranscodeStream(.stream(url, customHeaders: [:], playbackSong: lossless)))
    }
}

@Suite("Quality change applies from the next song")
struct NextSongQualityChangeTests {
    @Test func streamedSuccessorIsPreparedAgain() {
        #expect(StreamContinuityPolicy.shouldReprepareNext(preparedSourceIsLocal: false, preparationInFlight: false,
                                                           alreadySelected: false, transitionPending: false))
        #expect(StreamContinuityPolicy.shouldReprepareNext(preparedSourceIsLocal: nil, preparationInFlight: true,
                                                           alreadySelected: false, transitionPending: false))
    }

    @Test func downloadedSuccessorsAndRunningTransitionsAreLeftAlone() {
        #expect(!StreamContinuityPolicy.shouldReprepareNext(preparedSourceIsLocal: true, preparationInFlight: false,
                                                            alreadySelected: false, transitionPending: false))
        #expect(!StreamContinuityPolicy.shouldReprepareNext(preparedSourceIsLocal: nil, preparationInFlight: false,
                                                            alreadySelected: false, transitionPending: false))
        #expect(!StreamContinuityPolicy.shouldReprepareNext(preparedSourceIsLocal: false, preparationInFlight: false,
                                                            alreadySelected: true, transitionPending: false))
        #expect(!StreamContinuityPolicy.shouldReprepareNext(preparedSourceIsLocal: false, preparationInFlight: true,
                                                            alreadySelected: false, transitionPending: true))
    }
}

@Suite("MP4 edit list priming")
struct MP4EditListTests {
    private func box(_ type: String, _ payload: [UInt8]) -> [UInt8] {
        let size = UInt32(8 + payload.count)
        return [UInt8(size >> 24), UInt8(size >> 16 & 0xFF), UInt8(size >> 8 & 0xFF), UInt8(size & 0xFF)]
            + Array(type.utf8) + payload
    }
    private func u32(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
    private func i32(_ v: Int32) -> [UInt8] { u32(UInt32(bitPattern: v)) }

    /// An FFmpeg-style m4a: movie timescale 1000, media timescale 44100, one edit that skips
    /// `priming` samples and plays `audibleMs` milliseconds.
    private func file(priming: Int32, audibleMs: UInt32, mediaDuration: UInt32,
                      extraEmptyEdit: Bool = false, secondRealEdit: Bool = false) -> Data {
        let mvhd = box("mvhd", [0, 0, 0, 0] + u32(0) + u32(0) + u32(1000) + u32(audibleMs))
        let mdhd = box("mdhd", [0, 0, 0, 0] + u32(0) + u32(0) + u32(44_100) + u32(mediaDuration) + [0, 0, 0, 0])
        let hdlr = box("hdlr", [0, 0, 0, 0] + u32(0) + Array("soun".utf8) + [UInt8](repeating: 0, count: 12))
        var entries: [[UInt8]] = []
        if extraEmptyEdit { entries.append(u32(10) + i32(-1) + u32(0x0001_0000)) }
        entries.append(u32(audibleMs) + i32(priming) + u32(0x0001_0000))
        if secondRealEdit { entries.append(u32(5) + i32(0) + u32(0x0001_0000)) }
        let elst = box("elst", [0, 0, 0, 0] + u32(UInt32(entries.count)) + entries.flatMap { $0 })
        let trak = box("trak", box("edts", elst) + box("mdia", mdhd + hdlr + box("minf", [])))
        let bytes = box("ftyp", Array("M4A ".utf8) + u32(0)) + box("moov", mvhd + trak) + box("mdat", [1, 2, 3, 4])
        return Data(bytes)
    }

    private func trim(_ data: Data, sampleRate: Double = 44_100) -> MP4EditList.Trim? {
        MP4EditList.trim(fileSize: UInt64(data.count), sampleRate: sampleRate) { offset, count in
            guard offset < UInt64(data.count) else { return nil }
            let start = Int(offset)
            return data.subdata(in: start..<min(data.count, start + count))
        }
    }

    @Test func ffmpegPrimingAndRemainderComeFromTheEditList() throws {
        // 10 s audible at 44.1 kHz = 441000 frames; FFmpeg's native encoder primes 1024.
        let total: UInt32 = 1024 + 441_000 + 600
        let result = try #require(trim(file(priming: 1024, audibleMs: 10_000, mediaDuration: total)))
        #expect(result.primingFrames == 1024)
        #expect(result.validFrames == 441_000)
        #expect(result.remainderFrames == 600)
    }

    @Test func emptyEditsAreSkippedAndSeveralRealEditsAreNotATrim() {
        let total: UInt32 = 2112 + 441_000 + 300
        #expect(trim(file(priming: 2112, audibleMs: 10_000, mediaDuration: total, extraEmptyEdit: true))?.primingFrames == 2112)
        #expect(trim(file(priming: 2112, audibleMs: 10_000, mediaDuration: total, secondRealEdit: true)) == nil)
    }

    @Test func anEditThatCutsRealAudioIsRejected() {
        // Claims 20% of the track is priming: not an encoder trim.
        #expect(trim(file(priming: 110_250, audibleMs: 10_000, mediaDuration: 551_250)) == nil)
        // Nothing to trim.
        #expect(trim(file(priming: 0, audibleMs: 10_000, mediaDuration: 441_000)) == nil)
    }
}
