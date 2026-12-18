// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic

// SwiftSonic only makes its lyrics types Decodable. Luma caches a fetched LyricsList in SwiftData
// as JSON, so it adds Encodable here, after the fact. The compiler cannot synthesise encoding for
// types declared in another module, so each `encode(to:)` is written out by hand. The key names
// match the ones SwiftSonic decodes, so a cached payload reads back through the library decoder.
// Optional values are omitted when nil, and the field order is the order of the calls below.

extension Line: @retroactive Encodable {
    private enum Field: String, CodingKey { case value, start }
    public func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: Field.self)
        try fields.encode(value, forKey: .value)
        try fields.encodeIfPresent(start, forKey: .start)
    }
}

extension LyricsKind: @retroactive Encodable {
    public func encode(to encoder: any Encoder) throws {
        var single = encoder.singleValueContainer()
        try single.encode(rawValue)
    }
}

extension LyricsAgent: @retroactive Encodable {
    private enum Field: String, CodingKey { case id, role, voiceIndex, displayRole }
    public func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: Field.self)
        try fields.encode(id, forKey: .id)
        try fields.encode(role, forKey: .role)
        try fields.encodeIfPresent(voiceIndex, forKey: .voiceIndex)
        try fields.encodeIfPresent(displayRole, forKey: .displayRole)
    }
}

extension LyricCue: @retroactive Encodable {
    private enum Field: String, CodingKey { case start, end, value, byteStart, byteEnd }
    public func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: Field.self)
        try fields.encode(start, forKey: .start)
        try fields.encodeIfPresent(end, forKey: .end)
        try fields.encode(value, forKey: .value)
        try fields.encode(byteStart, forKey: .byteStart)
        try fields.encode(byteEnd, forKey: .byteEnd)
    }
}

extension CueLine: @retroactive Encodable {
    private enum Field: String, CodingKey { case index, start, end, value, agentId, cue }
    public func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: Field.self)
        try fields.encode(index, forKey: .index)
        try fields.encodeIfPresent(start, forKey: .start)
        try fields.encodeIfPresent(end, forKey: .end)
        try fields.encode(value, forKey: .value)
        try fields.encodeIfPresent(agentId, forKey: .agentId)
        try fields.encode(cue, forKey: .cue)
    }
}

extension StructuredLyrics: @retroactive Encodable {
    private enum Field: String, CodingKey {
        case lang, synced, line, displayArtist, displayTitle, offset
        case kind, agents, cueLine
    }
    public func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: Field.self)
        try fields.encodeIfPresent(lang, forKey: .lang)
        try fields.encode(synced, forKey: .synced)
        try fields.encode(line, forKey: .line)
        try fields.encodeIfPresent(displayArtist, forKey: .displayArtist)
        try fields.encodeIfPresent(displayTitle, forKey: .displayTitle)
        try fields.encode(offset, forKey: .offset)
        try fields.encodeIfPresent(kind, forKey: .kind)
        // Empty agent and cue arrays are omitted rather than written as [].
        try fields.encodeIfPresent(agents.isEmpty ? nil : agents, forKey: .agents)
        try fields.encodeIfPresent(cueLine.isEmpty ? nil : cueLine, forKey: .cueLine)
    }
}

extension LyricsList: @retroactive Encodable {
    private enum Field: String, CodingKey { case structuredLyrics }
    public func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: Field.self)
        try fields.encode(structuredLyrics, forKey: .structuredLyrics)
    }
}
