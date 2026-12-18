// TranscodingTests.swift — SwiftSonicTests
//
// The OpenSubsonic transcoding extension: getTranscodeDecision is a POST with a
// JSON ClientInfo body; getTranscodeStream passes transcodeParams through.

import Testing
import Foundation
@testable import SwiftSonic

@Suite("transcoding")
struct TranscodingTests {
    private let info = SwiftSonicClient.TranscodeClientInfo(
        name: "Luma", platform: "iOS",
        directPlayProfiles: [.init(containers: ["flac"], audioCodecs: ["flac"], maxAudioChannels: 2)],
        transcodingProfiles: [.init(container: "flac", audioCodec: "flac", maxAudioChannels: 2)],
        codecProfiles: [.init(name: "flac", limitations: [
            .init(name: .audioSamplerate, comparison: .lessThanEqual, values: ["44100"], required: true),
            .init(name: .audioBitdepth, comparison: .lessThanEqual, values: ["16"], required: true),
        ])]
    )

    @Test("posts ClientInfo as JSON and decodes the decision")
    func postsAndDecodes() async throws {
        let mock = MockHTTPTransport()
        mock.enqueue(Data("""
        {"subsonic-response":{"status":"ok","version":"1.16.1","openSubsonic":true,
         "transcodeDecision":{"canDirectPlay":false,"canTranscode":true,
          "transcodeReason":["AudioSamplerateNotSupported"],"transcodeParams":"a b&c",
          "sourceStream":{"protocol":"http","container":"flac","codec":"flac","audioSamplerate":96000,"audioBitdepth":24},
          "transcodeStream":{"protocol":"http","container":"flac","codec":"flac","audioChannels":2,
                             "audioSamplerate":44100,"audioBitdepth":16}}}}
        """.utf8))
        let client = SwiftSonicClient(configuration: .test, transport: mock)
        let decision = try await client.transcodeDecision(mediaId: "42", clientInfo: info)

        let request = try #require(mock.lastRequest)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path.hasSuffix("/rest/getTranscodeDecision.view") == true)
        #expect(mock.queryItem(named: "mediaId") == "42")
        #expect(mock.queryItem(named: "mediaType") == "song")
        let body = try #require(request.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let codec = try #require((json["codecProfiles"] as? [[String: Any]])?.first)
        #expect(codec["type"] as? String == "AudioCodec")
        let limits = try #require(codec["limitations"] as? [[String: Any]])
        #expect(limits.first?["name"] as? String == "audioSamplerate")
        #expect(limits.first?["comparison"] as? String == "LessThanEqual")
        #expect((json["transcodingProfiles"] as? [[String: Any]])?.first?["protocol"] as? String == "http")

        #expect(!decision.canDirectPlay && decision.canTranscode)
        #expect(decision.transcodeParams == "a b&c")
        #expect(decision.transcodeStream?.audioSamplerate == 44100)
        #expect(decision.transcodeStream?.audioBitdepth == 16)
        #expect(decision.sourceStream?.audioSamplerate == 96000)
    }

    @Test("stream URL carries transcodeParams verbatim")
    func streamURL() throws {
        let client = SwiftSonicClient(configuration: .test, transport: MockHTTPTransport())
        let url = try #require(client.transcodeStreamURL(mediaId: "42", transcodeParams: "a b&c", offset: 30))
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(url.path.hasSuffix("/rest/getTranscodeStream.view"))
        #expect(items.first { $0.name == "transcodeParams" }?.value == "a b&c")
        #expect(items.first { $0.name == "offset" }?.value == "30")
        #expect(items.first { $0.name == "mediaType" }?.value == "song")
    }
}
