// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

nonisolated enum LumaError: Error, Sendable {
    case serverNotConfigured
    /// Server row exists in SwiftData but the Keychain password is gone
    /// (common after Bundle ID / team changes). User must re-enter credentials.
    case credentialsMissing
    case connectionFailed(underlying: any Error & Sendable)
    case mediaNotFound(songId: String)
    case cacheStorageFailed(underlying: any Error & Sendable)
    case downloadFailed(songId: String, underlying: any Error & Sendable)
    case keychainReadFailed(OSStatus)
    case keychainWriteFailed(OSStatus)
    case keychainDeleteFailed(OSStatus)
    case invalidServerURL(String)
    /// Header name contains characters outside the RFC 7230 tchar set.
    case invalidHeaderName(key: String)
    /// Header value contains \r, \n, or \0 — would enable header-splitting attacks.
    case invalidHeaderValue(key: String)
    case serverNotFound(id: UUID)
    case seekUnavailable
    case dolbyAtmosCellularRestricted
    case playbackMethodUnavailable
    case notImplemented
    /// Requested media is not downloaded and device is offline.
    case offlineUnavailable(songId: String)
    /// Smart Shuffle returned no eligible tracks (library too small or no downloads offline).
    case smartShuffleEmpty
    /// All album fetches failed while building the artist's full track list.
    case artistTracksUnavailable
    /// An operation exceeded its allowed time budget and was cancelled.
    case playbackFailed(PlaybackFailure)
    case timeout
}

extension LumaError: LocalizedError {
    private static func localized(_ key: String, _ arguments: CVarArg...) -> String {
        let format = String(
            localized: String.LocalizationValue(key),
            bundle: AppUILanguage.localizationBundle,
            locale: AppUILanguage.locale
        )
        return String(format: format, arguments: arguments)
    }

    nonisolated var errorDescription: String? {
        switch self {
        case .serverNotConfigured:
            return Self.localized("No server configured. Add a server in Settings.")
        case .credentialsMissing:
            return Self.localized("The server password is missing. Enter it again in Settings > Server Configuration.")
        case .connectionFailed:
            return Self.localized("Couldn’t connect to the server. Check the connection and try again.")
        case .mediaNotFound:
            return Self.localized("This song isn’t available on the server.")
        case .cacheStorageFailed:
            return Self.localized("Couldn’t save to the cache. Check available storage and try again.")
        case .downloadFailed:
            return Self.localized("Couldn’t download the song. Check the connection and storage, then try again.")
        case .keychainReadFailed:
            return Self.localized("Couldn’t read the saved credentials. Try again.")
        case .keychainWriteFailed:
            return Self.localized("Couldn’t save the credentials. Try again.")
        case .keychainDeleteFailed:
            return Self.localized("Couldn’t remove the saved credentials. Try again.")
        case .invalidServerURL:
            return Self.localized("Enter a valid server URL.")
        case .invalidHeaderName(let key):
            return Self.localized("The header “%@” contains invalid characters.", key)
        case .invalidHeaderValue(let key):
            return Self.localized("The header “%@” contains an invalid value.", key)
        case .serverNotFound:
            return Self.localized("The server could not be found. Add it again.")
        case .seekUnavailable:
            return Self.localized("Unable to load audio at the requested position. Try seeking again.")
        case .dolbyAtmosCellularRestricted:
            return Self.localized("Dolby Atmos streaming over cellular is disabled. Connect to Wi-Fi, download the song, or change the Dolby Atmos setting.")
        case .playbackMethodUnavailable:
            return Self.localized("The selected server playback method is unavailable. Choose Automatic or OpenSubsonic, or check the server support.")
        case .notImplemented:
            return Self.localized("This feature isn’t available yet.")
        case .offlineUnavailable:
            return Self.localized("This song isn’t downloaded. Connect to the internet or download it first.")
        case .smartShuffleEmpty:
            return Self.localized("There aren’t enough downloaded songs for Smart Shuffle. Download more music or try again.")
        case .artistTracksUnavailable:
            return Self.localized("Couldn’t load tracks for this artist. Check the connection and try again.")
        case .playbackFailed(let failure):
            return failure.errorDescription
        case .timeout:
            return Self.localized("The request timed out. Check the connection and try again.")
        }
    }
}
