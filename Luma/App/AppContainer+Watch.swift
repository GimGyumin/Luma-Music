// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import AVFoundation
import SwiftSonic
import UIKit

extension AppContainer {
    /// Gives the watch link its services. UIKit image work stays here so the service layer stays
    /// platform-neutral.
    func connectWatch(_ connection: PhoneWatchConnection) {
        let handler = WatchRemoteHandler(
            player: playerService,
            playerState: playerState,
            serverState: serverState,
            library: libraryService,
            favorites: favoritesService,
            radio: radioService,
            output: { Self.watchOutput(of: AVAudioSession.sharedInstance().currentRoute) },
            coverID: { [weak self] song in
                self?.playbackCoverId(for: song) ?? song.effectiveCoverArtId
            },
            artwork: { [artworkImageCache] id, pixels in
                guard let image = await artworkImageCache.load(coverArtId: id, tier: .thumb) else { return nil }
                return await Self.watchArtwork(from: image, pixels: pixels)
            },
            addresses: { [weak self] songs, options in
                guard let self else { throw WatchFailure.notReady }
                return try await self.watchStreamAddresses(for: songs, options: options)
            },
            account: { [weak self] in
                guard let self else { throw WatchFailure.notReady }
                return try await self.watchAccount()
            },
            addToPlaylist: { [libraryService, playlistService] playlistID, subject in
                let songs: [Song]
                switch subject {
                case .song(let id): songs = [try await libraryService.song(id: id)]
                case .album(let id): songs = try await libraryService.displayAlbum(id: id).song ?? []
                case .artist: throw WatchFailure.notFound
                }
                guard !songs.isEmpty else { throw WatchFailure.notFound }
                try await playlistService.addTracks(playlistId: playlistID, songs: songs)
            },
            shareLink: { [libraryService, serverService] subject in
                let sharedID: String
                let options: ShareOptions
                switch subject {
                case .song(let id):
                    let song = try await libraryService.song(id: id)
                    sharedID = song.id
                    options = await ShareSettings.shared.makeOptions(trackTitle: song.title, albumTitle: song.album)
                case .album(let id):
                    let album = try await libraryService.album(id: id)
                    sharedID = album.id
                    options = await ShareSettings.shared.makeAlbumOptions(albumName: album.name)
                case .artist: throw WatchFailure.notFound
                }
                return try await ShareService.createShare(id: sharedID, options: options, serverService: serverService)
            },
            // Same gate Siri uses: set once the saved account has loaded after a cold launch.
            waitUntilReady: { await SiriBootGate.waitUntilReady() }
        )
        connection.attach(handler: handler, playerState: playerState)
        watchDownloads = connection
    }

    /// Signed addresses the watch can play by itself. The password stays in the Keychain; the
    /// addresses carry the account's token and the watch keeps them in memory only.
    private func watchStreamAddresses(for songs: [DisplayableSong],
                                      options: WatchStreamSigner.Options) async throws -> WatchStreamAddresses {
        guard let server = serverState.activeServer else { throw WatchFailure.signedOut }
        let serverID = server.id
        let library = URL(string: server.baseURL).map {
            WatchLink.library(serverURL: $0, username: server.username)
        }
        let context = try await serverService.requestContext(serverID: serverID)
        let requested = songs.map { song in
            WatchStreamSigner.Song(
                id: mediaIdentityService.resolveCurrentID(song.id, serverId: serverID, entityType: .song),
                format: song.audioFormat, bitRateKbps: song.bitRate)
        }
        guard let signed = await WatchStreamSigner.addresses(for: requested, client: context.client, options: options) else {
            throw WatchFailure.unavailable
        }
        return WatchStreamAddresses(signed: signed, headers: context.credentials.customHeaders,
                                    library: library)
    }

    /// What the watch needs to reach the server without the iPhone. Accounts signed in without
    /// a password have no token to share.
    private func watchAccount() async throws -> WatchReply {
        guard let server = serverState.activeServer else { throw WatchFailure.signedOut }
        let context = try await serverService.requestContext(serverID: server.id)
        guard let url = URL(string: server.baseURL) else { throw WatchFailure.unavailable }
        guard !context.credentials.password.isEmpty,
              case .saltedToken(let username, let token, let salt) = AuthMethod.saltedToken(
                username: server.username, password: context.credentials.password) else {
            return .noTicket(library: WatchLink.library(serverURL: url, username: server.username))
        }
        return .account(WatchAccount(serverURL: url, username: username, token: token, salt: salt,
                                     headers: context.credentials.customHeaders))
    }

    /// The iPhone's output as the watch names it.
    static func watchOutput(of route: AVAudioSessionRouteDescription) -> WatchOutput? {
        guard let port = route.outputs.first else { return nil }
        let kind: WatchOutput.Kind = switch port.portType {
        case .builtInSpeaker, .builtInReceiver: .phone
        case .headphones, .usbAudio: .headphones
        case .bluetoothA2DP, .bluetoothLE, .bluetoothHFP:
            port.portName.localizedCaseInsensitiveContains("AirPods") ? .airPods : .headphones
        case .airPlay: .airPlay
        case .carAudio: .car
        default: .other
        }
        // The built-in speaker's port name is the system's "Speaker"; the watch says "iPhone".
        return WatchOutput(name: kind == .phone ? "iPhone" : port.portName, kind: kind)
    }

    /// A JPEG no larger than `pixels` on its longer side and small enough for one message.
    nonisolated static func watchArtwork(from image: PlatformImage, pixels: Int) async -> Data? {
        let longest = max(image.size.width, image.size.height) * image.scale
        guard longest > 0 else { return nil }
        let ratio = min(1, CGFloat(min(max(pixels, 1), 480)) / longest)
        let size = CGSize(width: image.size.width * image.scale * ratio,
                          height: image.size.height * image.scale * ratio)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        for quality in [0.75, 0.5, 0.3] as [CGFloat] {
            if let data = resized.jpegData(compressionQuality: quality), data.count <= WatchLink.maximumArtworkBytes {
                return data
            }
        }
        return nil
    }
}
