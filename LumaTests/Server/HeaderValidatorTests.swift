// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
@testable import Luma

/// Header names must be RFC 7230 tokens; header values may hold anything
/// except bytes that would let a value break out into a new header line.
@Suite("HeaderValidator")
struct HeaderValidatorTests {

    // MARK: - Names that must be accepted

    @Test(arguments: ["Authorization", "content-type", "X-Request-Id", "CF-Access-Client-Id", "x123"])
    func acceptsCommonHeaderNames(_ name: String) {
        #expect(HeaderValidator.isValidName(name))
    }

    /// The full set of punctuation that RFC 7230 §3.2.6 allows inside a token.
    @Test(arguments: ["!", "#", "$", "%", "&", "'", "*", "+", "-", ".", "^", "_", "`", "|", "~"])
    func acceptsEveryTcharSymbol(_ symbol: String) {
        let wrapped = "a" + symbol + "b"
        #expect(HeaderValidator.isValidName(wrapped), "tchar '\(symbol)' should be valid")
    }

    // MARK: - Names that must be rejected

    @Test(arguments: [
        "",          // nothing at all
        "My Header", // space is not a tchar
        "Host:",     // the colon separates name from value
        "user@host", // '@' is a separator, not a tchar
    ])
    func rejectsNamesWithSeparatorsOrNothing(_ name: String) {
        #expect(HeaderValidator.isValidName(name) == false)
    }

    @Test(arguments: ["Héader", "头部"])
    func rejectsNonASCIINames(_ name: String) {
        #expect(HeaderValidator.isValidName(name) == false)
    }

    @Test(arguments: ["header\r", "header\n", "header\0"])
    func rejectsControlCharactersInNames(_ name: String) {
        #expect(HeaderValidator.isValidName(name) == false)
    }

    // MARK: - Values that must be accepted

    @Test func acceptsEmptyValue() {
        // RFC 7230 permits a header with no value.
        #expect(HeaderValidator.isValidValue(""))
    }

    @Test(arguments: [
        "Bearer eyJhbGciOiJSUzI1NiJ9",
        "application/json; charset=utf-8",
        "no-cache, no-store",
    ])
    func acceptsOrdinaryValues(_ value: String) {
        #expect(HeaderValidator.isValidValue(value))
    }

    @Test(arguments: ["value with spaces", "value\twith\ttabs"])
    func acceptsInnerWhitespace(_ value: String) {
        #expect(HeaderValidator.isValidValue(value))
    }

    // MARK: - Values that must be rejected

    @Test(arguments: ["value\r", "\rleading", "value\n", "\nleading", "value\0"])
    func rejectsLineBreaksAndNul(_ value: String) {
        #expect(HeaderValidator.isValidValue(value) == false)
    }

    /// A value that smuggles a second header line in must never pass.
    @Test(arguments: ["legit\r\nInjected: evil", "ok\nSet-Cookie: session=hijacked"])
    func rejectsHeaderSplittingAttempts(_ value: String) {
        #expect(HeaderValidator.isValidValue(value) == false)
    }
}
