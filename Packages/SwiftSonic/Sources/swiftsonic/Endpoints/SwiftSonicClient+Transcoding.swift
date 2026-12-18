// SwiftSonicClient+Transcoding.swift — SwiftSonic
//
// The OpenSubsonic "transcoding" extension (version 1): getTranscodeDecision and
// getTranscodeStream. Written from the OpenSubsonic specification.
//
// The client describes what it can play; the server answers whether the original
// can be played as is or how it will be converted, and returns opaque
// `transcodeParams` for the stream request. Gate calls behind
// `capabilities.supports(.transcoding)`.

import Foundation

public extension SwiftSonicClient {

    /// What the client can play (OpenSubsonic `ClientInfo`).
    struct TranscodeClientInfo: Encodable, Sendable, Hashable {
        public struct DirectPlayProfile: Encodable, Sendable, Hashable {
            public var containers: [String]
            public var audioCodecs: [String]
            public var protocols: [String]
            public var maxAudioChannels: Int?
            public init(containers: [String], audioCodecs: [String], protocols: [String] = ["http"],
                        maxAudioChannels: Int? = nil) {
                self.containers = containers
                self.audioCodecs = audioCodecs
                self.protocols = protocols
                self.maxAudioChannels = maxAudioChannels
            }
        }

        public struct TranscodingProfile: Encodable, Sendable, Hashable {
            public var container: String
            public var audioCodec: String
            public var `protocol`: String
            public var maxAudioChannels: Int?
            public init(container: String, audioCodec: String, protocol: String = "http", maxAudioChannels: Int? = nil) {
                self.container = container
                self.audioCodec = audioCodec
                self.protocol = `protocol`
                self.maxAudioChannels = maxAudioChannels
            }
        }

        public struct Limitation: Encodable, Sendable, Hashable {
            public enum Name: String, Encodable, Sendable {
                case audioChannels, audioBitrate, audioProfile, audioSamplerate, audioBitdepth
            }
            public enum Comparison: String, Encodable, Sendable {
                case equals = "Equals", notEquals = "NotEquals"
                case lessThanEqual = "LessThanEqual", greaterThanEqual = "GreaterThanEqual"
            }
            public var name: Name
            public var comparison: Comparison
            public var values: [String]
            public var required: Bool
            public init(name: Name, comparison: Comparison, values: [String], required: Bool) {
                self.name = name
                self.comparison = comparison
                self.values = values
                self.required = required
            }
        }

        public struct CodecProfile: Encodable, Sendable, Hashable {
            public var type = "AudioCodec"
            public var name: String
            public var limitations: [Limitation]
            public init(name: String, limitations: [Limitation]) {
                self.name = name
                self.limitations = limitations
            }
        }

        public var name: String
        public var platform: String
        public var maxAudioBitrate: Int?
        public var maxTranscodingAudioBitrate: Int?
        public var directPlayProfiles: [DirectPlayProfile]
        public var transcodingProfiles: [TranscodingProfile]
        public var codecProfiles: [CodecProfile]

        public init(name: String, platform: String, maxAudioBitrate: Int? = nil,
                    maxTranscodingAudioBitrate: Int? = nil, directPlayProfiles: [DirectPlayProfile],
                    transcodingProfiles: [TranscodingProfile], codecProfiles: [CodecProfile]) {
            self.name = name
            self.platform = platform
            self.maxAudioBitrate = maxAudioBitrate
            self.maxTranscodingAudioBitrate = maxTranscodingAudioBitrate
            self.directPlayProfiles = directPlayProfiles
            self.transcodingProfiles = transcodingProfiles
            self.codecProfiles = codecProfiles
        }
    }

    /// A stream the server describes (OpenSubsonic `StreamDetails`).
    struct TranscodeStreamDetails: Decodable, Sendable, Hashable {
        public let `protocol`: String?
        public let container: String?
        public let codec: String?
        public let audioChannels: Int?
        public let audioBitrate: Int?
        public let audioProfile: String?
        public let audioSamplerate: Int?
        public let audioBitdepth: Int?
    }

    /// The server's answer (OpenSubsonic `transcodeDecision`).
    struct TranscodeDecision: Decodable, Sendable, Hashable {
        public let canDirectPlay: Bool
        public let canTranscode: Bool
        public let transcodeReason: [String]?
        public let errorReason: String?
        public let transcodeParams: String?
        public let sourceStream: TranscodeStreamDetails?
        public let transcodeStream: TranscodeStreamDetails?
    }

    /// Asks how `mediaId` would reach a client described by `clientInfo`.
    func transcodeDecision(mediaId: String, mediaType: String = "song",
                           clientInfo: TranscodeClientInfo) async throws -> TranscodeDecision {
        let body = try JSONEncoder().encode(clientInfo)
        let envelope: SubsonicEnvelope<TranscodeDecisionPayload> = try await performDecode(
            endpoint: "getTranscodeDecision",
            params: ["mediaId": mediaId, "mediaType": mediaType],
            jsonBody: body
        )
        return try unwrapRequired(envelope.payload?.value, endpoint: "getTranscodeDecision")
    }

    /// Authenticated URL of the converted stream. Pass `transcodeParams` exactly
    /// as the decision returned it.
    nonisolated func transcodeStreamURL(mediaId: String, mediaType: String = "song",
                                        transcodeParams: String, offset: Int? = nil) -> URL? {
        var params = ["mediaId": mediaId, "mediaType": mediaType, "transcodeParams": transcodeParams]
        if let offset { params["offset"] = String(offset) }
        return requestBuilder.mediaURL(endpoint: "getTranscodeStream", params: params)
    }
}

struct TranscodeDecisionPayload: SubsonicPayload {
    static let payloadKey = "transcodeDecision"
    let value: SwiftSonicClient.TranscodeDecision

    init(from decoder: Decoder) throws {
        value = try SwiftSonicClient.TranscodeDecision(from: decoder)
    }
}
