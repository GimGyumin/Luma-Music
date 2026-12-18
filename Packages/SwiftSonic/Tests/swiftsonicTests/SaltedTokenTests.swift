// SaltedTokenTests.swift — SwiftSonicTests

import CryptoKit
import Foundation
import Testing
@testable import SwiftSonic

@Suite("Salted token authentication")
struct SaltedTokenTests {
    @Test("The token made from a password matches the Subsonic formula")
    func tokenMatchesPassword() {
        guard case .saltedToken(let username, let token, let salt) = AuthMethod.saltedToken(
            username: "alice", password: "secret") else {
            Issue.record("Expected a salted token")
            return
        }
        let expected = Insecure.MD5.hash(data: Data(("secret" + salt).utf8))
            .map { String(format: "%02x", $0) }.joined()
        #expect(username == "alice")
        #expect(token == expected)
    }

    @Test("Requests carry the given token and salt, and no password")
    func requestCarriesToken() throws {
        let configuration = ServerConfiguration(
            serverURL: URL(string: "https://music.example.com")!,
            auth: .saltedToken(username: "alice", token: "t0ken", salt: "s4lt"))
        let url = try #require(try RequestBuilder(configuration: configuration).request(endpoint: "ping").url)
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.contains(URLQueryItem(name: "u", value: "alice")))
        #expect(items.contains(URLQueryItem(name: "t", value: "t0ken")))
        #expect(items.contains(URLQueryItem(name: "s", value: "s4lt")))
        #expect(!items.contains { $0.name == "p" })
        #expect(String(describing: configuration.auth) == "saltedToken(username: \"alice\", token: \"***\")")
    }
}
