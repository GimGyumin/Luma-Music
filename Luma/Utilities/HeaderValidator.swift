// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// Checks user-supplied HTTP header names and values before they are sent, following the
/// token and field-value grammar of RFC 7230.
nonisolated enum HeaderValidator {

    /// A name is valid when it is non-empty and made only of RFC 7230 `tchar` characters:
    /// ASCII letters, digits and the symbols listed in `tokenSymbols`.
    static func isValidName(_ name: String) -> Bool {
        guard !name.isEmpty else { return false }
        return name.unicodeScalars.allSatisfy(isTokenCharacter)
    }

    /// A value is valid when it holds no carriage return, line feed or NUL.
    ///
    /// The check walks Unicode scalars on purpose: a `\r\n` pair forms one grapheme cluster
    /// in Swift, so `String.contains("\r")` would miss a carriage return inside it.
    static func isValidValue(_ value: String) -> Bool {
        !value.unicodeScalars.contains { forbiddenValueScalars.contains($0.value) }
    }

    /// Non-alphanumeric characters that RFC 7230 allows in a token.
    private static let tokenSymbols = Set("!#$%&'*+-.^_`|~".unicodeScalars)

    /// NUL, line feed and carriage return: anything that could end or split a header line.
    private static let forbiddenValueScalars: Set<UInt32> = [0x00, 0x0A, 0x0D]

    private static func isTokenCharacter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x30...0x39, 0x41...0x5A, 0x61...0x7A:
            // 0-9, A-Z, a-z
            return true
        default:
            return tokenSymbols.contains(scalar)
        }
    }
}
