// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import CryptoKit
import Foundation

/// Messages between the iPhone app and its watchOS companion. Compiled into both targets.
///
/// While the iPhone is in reach it answers every request. Without it, the watch answers the
/// library ones itself with the account ticket the iPhone gave it (`WatchAccount`).

/// Where the sound comes out. watchOS gives an app no way to change the iPhone's route.
nonisolated struct WatchOutput: Codable, Equatable, Sendable {
    nonisolated enum Kind: String, Codable, Sendable {
        /// `watch` is only ever reported by the watch about its own playback.
        case phone, airPods, headphones, airPlay, car, watch, other
    }

    var name: String
    var kind: Kind
}

/// What the iPhone is playing.
nonisolated struct WatchNowPlaying: Codable, Equatable, Sendable {
    var trackID: String
    var title: String
    var artist: String?
    var album: String?
    var artworkID: String?
    var isPlaying: Bool
    var isLoading: Bool
    var position: TimeInterval
    var duration: TimeInterval
    /// When `position` was read on the iPhone, so the watch can advance it without more messages.
    var sampledAt: Date
    var isFavorite: Bool
    var isShuffled: Bool
    var repeatMode: RepeatMode
    var isLiveStream: Bool
    /// Changes whenever the iPhone's queue does, so Up Next knows to reload.
    var queueRevision: UInt64 = 0
    var output: WatchOutput? = nil
    /// Where Go to Artist and Go to Album lead; nil when the song does not say.
    var artistID: String? = nil
    var albumID: String? = nil

    /// Whether a watch that has `earlier` would show the same thing: elapsed time alone is
    /// not news, a jump in it is.
    func isSameReport(as earlier: WatchNowPlaying) -> Bool {
        var aligned = earlier
        aligned.position = position
        aligned.sampledAt = sampledAt
        return aligned == self && abs(earlier.position(at: sampledAt) - position) < 2
    }

    /// Elapsed time at `date`, extrapolated while audio is running.
    func position(at date: Date) -> TimeInterval {
        let running = isPlaying && !isLoading
        let elapsed = running ? position + max(0, date.timeIntervalSince(sampledAt)) : position
        return duration > 0 ? min(max(0, elapsed), duration) : max(0, elapsed)
    }

    /// 0…1 through the track; 0 for live streams and unknown durations.
    func progress(at date: Date) -> Double {
        guard !isLiveStream, duration > 0 else { return 0 }
        return position(at: date) / duration
    }
}

nonisolated struct WatchState: Codable, Equatable, Sendable {
    var nowPlaying: WatchNowPlaying?
    /// Orders pushes that can arrive by two routes.
    var sentAt: Date
}

nonisolated enum WatchTransportCommand: String, Codable, Sendable {
    /// `play` brings back the last session and `pause` hands it to the watch; the other
    /// transport controls are the system's.
    case play, pause, toggleShuffle, cycleRepeat, playSmartShuffle
    /// Queues songs like what was just heard after the current one.
    case playSimilar
}

/// A browsable list of containers.
nonisolated enum WatchBrowseSource: Codable, Hashable, Sendable {
    case playlists
    case recentAlbums
    case recentlyPlayed
    case albums
    case artists
    /// Every release of one kind by an artist.
    case artistShelf(id: String, WatchShelf.Kind)
    case similarArtists(id: String)
    /// More from the playing artist, or random albums when there is none.
    case suggestions
    case radio
    /// Artists and albums that match the text.
    case search(String)
}

/// A playable list of songs.
nonisolated enum WatchCollection: Codable, Hashable, Sendable {
    case album(id: String)
    case playlist(id: String)
    case favorites
    case topSongs(artistID: String)
    /// Everything by an artist, newest album first.
    case artist(id: String)
}

/// What can be starred, shared or added to a playlist.
nonisolated enum WatchSubject: Codable, Hashable, Sendable {
    case song(id: String)
    case album(id: String)
    case artist(id: String)
}

nonisolated struct WatchAlbumPage: Codable, Hashable, Sendable {
    var id: String
    var title: String
    var artist: String?
    var artistID: String?
    var artworkID: String?
    var isFavorite: Bool
}

/// One heading on an artist's page, with its first few releases.
nonisolated struct WatchShelf: Codable, Hashable, Identifiable, Sendable {
    nonisolated enum Kind: String, Codable, Sendable {
        case albums, singles, live, compilations
        /// Other artists' releases this one plays on.
        case featuring
    }

    static let length = 4

    var kind: Kind
    var items: [WatchItem]
    var hasMore: Bool

    var id: Kind { kind }
}

nonisolated struct WatchArtistPage: Codable, Hashable, Sendable {
    var id: String
    var name: String
    var artworkID: String?
    var isFavorite: Bool
    var latest: WatchItem?
    var shelves: [WatchShelf]
}

nonisolated struct WatchItem: Codable, Hashable, Identifiable, Sendable {
    nonisolated enum Kind: String, Codable, Sendable {
        case album, playlist, artist, station
    }

    var id: String
    var kind: Kind
    var title: String
    var subtitle: String?
    var artworkID: String?
    var year: Int? = nil
}

nonisolated struct WatchTrack: Codable, Hashable, Identifiable, Sendable {
    var trackID: String
    /// Position in the list the row came from. A queue can hold the same song twice.
    var index: Int
    var title: String
    var artist: String?
    var duration: TimeInterval
    var artworkID: String? = nil

    var id: Int { index }
}

/// What the watch wants stream addresses for, to play it itself.
nonisolated enum WatchStreamSource: Codable, Hashable, Sendable {
    /// The iPhone's queue from the playing row on.
    case queue
    /// `shuffleSeed` mixes the list the same way for every page and for the hand back.
    case collection(WatchCollection, shuffleSeed: UInt64?)
}

nonisolated struct WatchStream: Codable, Hashable, Sendable {
    /// `index` is the row in the source: the queue, or the (mixed) collection.
    var track: WatchTrack
    var album: String?
    var artworkID: String?
    /// Signed with the account's token. A downloaded song carries its file address instead.
    var url: URL
    /// The container the address delivers, which names a downloaded file.
    var fileExtension = "mp3"
    /// Tried when the player cannot play `url`, as some servers' HE-AAC streams.
    var fallbackURL: URL? = nil
    var artistID: String? = nil
    var albumID: String? = nil
}

nonisolated struct WatchStreamPage: Codable, Hashable, Sendable {
    var streams: [WatchStream]
    /// The account's custom headers, sent with every stream request.
    var headers: [String: String]
    var nextOffset: Int?
    /// Where to start the first stream of the first page.
    var position: TimeInterval
    /// How much of that position the first address already skips on the server.
    var skippedByServer: TimeInterval
    var repeatMode: RepeatMode
    /// The account the songs belong to (`WatchLink.library`), which downloads are filed under.
    var library: String? = nil
}

nonisolated struct WatchPage<Element: Codable & Hashable & Sendable>: Codable, Hashable, Sendable {
    var elements: [Element]
    /// Offset to request next, or nil at the end.
    var nextOffset: Int?

    /// The slice of `all` starting at `offset`. Pages keep each message under the
    /// WatchConnectivity payload limit (about 64 KB).
    static func slice(_ all: [Element], offset: Int, size: Int = WatchLink.pageSize) -> WatchPage {
        let start = min(max(0, offset), all.count)
        let end = min(start + size, all.count)
        return WatchPage(elements: Array(all[start..<end]), nextOffset: end < all.count ? end : nil)
    }
}

nonisolated enum WatchRequest: Codable, Equatable, Sendable {
    case state
    case transport(WatchTransportCommand)
    /// Carries the wanted value, so a stale star on the watch cannot undo a change made elsewhere.
    case setFavorite(trackID: String, Bool)
    /// The playing row and everything after it.
    case queue(offset: Int)
    case playQueueItem(index: Int, trackID: String)
    case browse(WatchBrowseSource, offset: Int)
    case tracks(WatchCollection, offset: Int)
    /// `startIndex` is nil for the Play and Shuffle buttons.
    case play(WatchCollection, startIndex: Int?, trackID: String?, shuffled: Bool)
    case artwork(id: String, pixels: Int)
    case playStation(id: String)
    /// For the queue, `offset` counts from the playing row; for a collection, from its start.
    /// `lowBandwidth` is set while the watch is off Wi-Fi.
    case streams(WatchStreamSource, offset: Int, lowBandwidth: Bool)
    /// Addresses to save a collection's songs on the watch, paged as `streams` is.
    case download(WatchCollection, offset: Int)
    /// The ticket that lets the watch reach the server without the iPhone.
    case account
    /// The watch hands playback back.
    case takeBack(WatchStreamSource, index: Int, trackID: String, position: TimeInterval)
    case addToPlaylist(id: String, WatchSubject)
    /// Creates a link on the server with the iPhone's sharing settings.
    case shareLink(WatchSubject)
    case album(id: String)
    case artist(id: String)
    /// Unlike `setFavorite`, for something that need not be playing.
    case star(WatchSubject, Bool)
    /// Adds to the iPhone's queue, after the playing song or at the end.
    case enqueue(WatchCollection, next: Bool)
}

nonisolated enum WatchFailure: String, Codable, Error, Sendable {
    /// The iPhone app has not finished starting.
    case notReady
    case signedOut
    /// The server could not be reached.
    case unavailable
    /// The row no longer matches what the iPhone holds.
    case notFound
    /// There is nothing like the current song to queue.
    case noSimilar
}

nonisolated enum WatchReply: Codable, Sendable {
    case state(WatchState)
    case items(WatchPage<WatchItem>)
    case tracks(WatchPage<WatchTrack>)
    case artwork(Data)
    case streams(WatchStreamPage)
    case account(WatchAccount)
    /// Signed in without a token the watch could use by itself.
    case noTicket(library: String)
    case link(URL)
    case album(WatchAlbumPage)
    case artist(WatchArtistPage)
    /// Done, with nothing to show for it.
    case done
    case failure(WatchFailure)
}

/// Enough to sign requests to the server, and no password: the token is the salted hash the
/// Subsonic API takes. The watch keeps it in its Keychain only.
nonisolated struct WatchAccount: Codable, Equatable, Sendable {
    var serverURL: URL
    var username: String
    var token: String
    var salt: String
    /// The account's custom headers, sent with every request.
    var headers: [String: String]

    var library: String { WatchLink.library(serverURL: serverURL, username: username) }
}

/// The iPhone asking the watch to save a collection, delivered even if the watch app is closed.
nonisolated struct WatchDownloadOrder: Codable, Equatable, Sendable {
    var collection: WatchCollection
    var title: String
    var artworkID: String?
}

/// SplitMix64: the same seed mixes the same list the same way on the iPhone and the watch.
nonisolated struct WatchShuffleGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

nonisolated enum WatchLink {
    /// Names one account on one server without carrying its address around.
    static func library(serverURL: URL, username: String) -> String {
        SHA256.hash(data: Data("\(serverURL.absoluteString)\n\(username)".utf8))
            .prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    static let pageSize = 40
    /// Signed addresses are long, so they travel in smaller pages.
    static let streamPageSize = 20
    /// Largest cover sent to the watch. A reply carries it as base64, a third larger, and the
    /// message limit is about 64 KB.
    static let maximumArtworkBytes = 40_000
    /// Key of the pushed state in the application context and in push messages.
    static let stateKey = "state"
    /// Key of a `WatchDownloadOrder` in transferred user info.
    static let downloadKey = "download"

    static func encode<Value: Encodable>(_ value: Value) throws -> Data {
        let encoder = JSONEncoder()
        // Base64 is full of slashes, and escaping each one wastes message space.
        encoder.outputFormatting = .withoutEscapingSlashes
        return try encoder.encode(value)
    }

    static func decode<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> Value {
        try JSONDecoder().decode(type, from: data)
    }
}
