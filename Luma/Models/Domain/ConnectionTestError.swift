// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic

/// Why a connection test against a server failed, in the terms the sign-in and
/// server-edit screens present to the user.
nonisolated enum ConnectionTestError: Error, Sendable, Equatable, LocalizedError {
    /// The address can't be parsed, or lacks a scheme or host.
    case invalidURL
    /// The hostname didn't resolve. A Local Network privacy block surfaces the same way.
    case dnsFailure
    /// The connection was refused or the network is unreachable.
    case cannotConnect
    /// No answer arrived before the timeout.
    case timeout
    /// The server's TLS certificate failed validation.
    case certificate
    /// App Transport Security refused a plain-HTTP connection.
    case atsBlocked
    /// The credentials were rejected (HTTP 401/403 or a Subsonic authentication code).
    case unauthorized
    /// Any other non-2xx HTTP status.
    case httpError(statusCode: Int)
    /// The Subsonic API reported an error.
    case subsonicError(code: SubsonicErrorCode, message: String?)
    /// Something answered, but not as a Subsonic/OpenSubsonic API.
    case notSubsonicServer
    /// The request couldn't be built because the client configuration is invalid.
    case invalidConfiguration
    /// A cross-domain redirect was refused to protect the credentials.
    case insecureRedirect
    /// Anything else, keeping the original error's domain and code.
    case unknown(domain: String, code: Int)

    /// Headline, explanation and diagnostic code for this failure.
    nonisolated var presentation: ConnectionErrorPresentation {
        ConnectionErrorPresentation(
            title: Self.localized(headlineKey),
            description: Self.localized(explanationKey),
            technicalCode: technicalCode
        )
    }

    nonisolated var errorDescription: String? {
        presentation.description
    }

    // MARK: - Catalog keys

    /// English headline; also the key in `Localizable.xcstrings`.
    private nonisolated var headlineKey: String {
        switch self {
        case .invalidURL: return "Invalid URL"
        case .dnsFailure: return "Server Not Found"
        case .cannotConnect: return "Can’t Connect to Server"
        case .timeout: return "Connection Timed Out"
        case .certificate: return "Certificate Error"
        case .atsBlocked: return "Connection Blocked"
        case .unauthorized: return "Authentication Failed"
        case .httpError: return "Server Error"
        case .subsonicError: return "Server Error"
        case .notSubsonicServer: return "Not a Subsonic Server"
        case .invalidConfiguration: return "Configuration Error"
        case .insecureRedirect: return "Insecure Redirect"
        case .unknown: return "Something Went Wrong"
        }
    }

    /// English explanation; also the key in `Localizable.xcstrings`.
    private nonisolated var explanationKey: String {
        switch self {
        case .invalidURL:
            return "Enter a complete address, such as https://music.example.com."
        case .dnsFailure:
            return "The hostname could not be resolved. Check the address and local network access in Settings > Privacy & Security > Local Network."
        case .cannotConnect:
            return "The server isn’t accepting connections. Check the port and make sure the server is running."
        case .timeout:
            return "The server took too long to respond. Check the network and try again."
        case .certificate:
            return "The server’s certificate couldn’t be verified. Check the server’s SSL configuration."
        case .atsBlocked:
            return "iOS blocked this connection. Use HTTPS or add an App Transport Security exception in the app configuration."
        case .unauthorized:
            return "The username or password is incorrect."
        case .httpError:
            return "The server returned an error response."
        case .subsonicError:
            return "The server returned an error."
        case .notSubsonicServer:
            return "The server didn’t respond as a Subsonic or Navidrome server. Check the address."
        case .invalidConfiguration:
            return "A configuration error prevented the connection. Check the server settings."
        case .insecureRedirect:
            return "The server redirected to a different domain. Check the server address."
        case .unknown:
            return "Try again. If the problem continues, check the server settings."
        }
    }

    // MARK: - Diagnostic code

    /// Untranslated code shown under the explanation so support can tell failures apart.
    private nonisolated var technicalCode: String {
        switch self {
        case .invalidURL: return "invalid-url"
        case .dnsFailure: return "dns-failure"
        case .cannotConnect: return "cannot-connect"
        case .timeout: return "timeout"
        case .certificate: return "certificate-error"
        case .atsBlocked: return "ats-blocked"
        case .unauthorized: return "unauthorized"
        case .httpError(let statusCode):
            return "http-\(statusCode)"
        case .subsonicError(let code, let message):
            let base = "subsonic-\(code.rawValue)"
            guard let message else { return base }
            return "\(base): \(message)"
        case .notSubsonicServer: return "not-subsonic"
        case .invalidConfiguration: return "invalid-config"
        case .insecureRedirect: return "insecure-redirect"
        case .unknown(let domain, let code):
            return "\(domain) \(code)"
        }
    }

    // MARK: - Localization

    /// Looks `key` up in the string catalog, honouring the in-app language override.
    private nonisolated static func localized(_ key: String) -> String {
        String(
            localized: String.LocalizationValue(key),
            bundle: AppUILanguage.localizationBundle,
            locale: AppUILanguage.locale
        )
    }
}
