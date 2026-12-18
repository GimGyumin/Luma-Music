// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.
//
// Independent implementation of an interoperability format (see
// docs/IMPLEMENTATION-PROVENANCE.md). Only the observable ID format is shared
// with the servers; no server source code is used.
//
// Format facts (observed on the wire):
// - A canonical item ID is a 128-bit unsigned number written as exactly 22
//   base-62 digits, most significant first, alphabet `0-9`, `a-z`, `A-Z`, padded
//   with leading `0`.
// - The Jellyfin-compatible API exposes the same 128 bits as 32 hexadecimal
//   digits (dashes optional, case-insensitive).
// - IDs whose 12 most significant bytes are zero form a reserved namespace:
//   byte 12 is a kind tag and bytes 13…15 a 24-bit value. Kind 3 is a playlist
//   entry whose value is the entry's index. Reserved IDs never map to items.

import Foundation

nonisolated enum NavidromeJellyfinIDCodec {
    private static let digits = Array("0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
    private static let canonicalLength = 22
    private static let playlistEntryKind: UInt128 = 3

    /// 22-digit base-62 ID → 32-digit lowercase hex. Nil for anything that is not
    /// a canonical ID (legacy server IDs stay opaque).
    static func jellyfinGUID(fromCanonicalID value: String) -> String? {
        guard let number = parseBase62(value) else { return nil }
        return hex(number)
    }

    /// Hex GUID → canonical ID. Nil for malformed input and for the reserved namespace.
    static func canonicalID(fromJellyfinGUID value: String) -> String? {
        guard let number = parseHex(value), !isReserved(number) else { return nil }
        return base62(number)
    }

    /// Playlist entry index carried in a reserved GUID, as a decimal string.
    static func playlistEntryID(fromJellyfinGUID value: String) -> String? {
        guard let number = parseHex(value), isReserved(number),
              (number >> 24) & 0xFF == playlistEntryKind else { return nil }
        return String(number & 0xFF_FFFF)
    }

    // MARK: - Number conversions

    private static func isReserved(_ number: UInt128) -> Bool {
        number >> 32 == 0   // the 96 most significant bits (12 bytes) are zero
    }

    private static func parseBase62(_ text: String) -> UInt128? {
        guard text.count == canonicalLength else { return nil }
        var value: UInt128 = 0
        for character in text {
            guard let digit = digitValue(character) else { return nil }
            let (shifted, overflowA) = value.multipliedReportingOverflow(by: 62)
            let (sum, overflowB) = shifted.addingReportingOverflow(UInt128(digit))
            guard !overflowA, !overflowB else { return nil }
            value = sum
        }
        return value
    }

    private static func base62(_ number: UInt128) -> String {
        var remaining = number
        var output = [Character](repeating: digits[0], count: canonicalLength)
        var position = canonicalLength - 1
        while remaining > 0, position >= 0 {
            output[position] = digits[Int(remaining % 62)]
            remaining /= 62
            position -= 1
        }
        return String(output)
    }

    private static func digitValue(_ character: Character) -> Int? {
        guard let ascii = character.asciiValue else { return nil }
        switch ascii {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): return Int(ascii - UInt8(ascii: "0"))
        case UInt8(ascii: "a")...UInt8(ascii: "z"): return Int(ascii - UInt8(ascii: "a")) + 10
        case UInt8(ascii: "A")...UInt8(ascii: "Z"): return Int(ascii - UInt8(ascii: "A")) + 36
        default: return nil
        }
    }

    private static func parseHex(_ text: String) -> UInt128? {
        let compact = text.filter { $0 != "-" }
        guard compact.count == 32 else { return nil }
        var value: UInt128 = 0
        for character in compact {
            guard let nibble = character.hexDigitValue else { return nil }
            value = value << 4 | UInt128(nibble)
        }
        return value
    }

    private static func hex(_ number: UInt128) -> String {
        let high = UInt64(truncatingIfNeeded: number >> 64)
        let low = UInt64(truncatingIfNeeded: number)
        return pad16(high) + pad16(low)
    }

    private static func pad16(_ value: UInt64) -> String {
        let text = String(value, radix: 16)
        return String(repeating: "0", count: 16 - text.count) + text
    }
}
