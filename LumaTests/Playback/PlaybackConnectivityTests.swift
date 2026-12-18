// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import Foundation
import Testing
@testable import Luma

@Suite("Playback across network changes", .serialized)
@MainActor
struct PlaybackConnectivityTests {
    private func path(online: Bool = true, wifi: Bool = false, cellular: Bool = false) -> PlaybackNetworkPath {
        PlaybackNetworkPath(online: online, wifi: wifi, cellular: cellular, expensive: cellular, constrained: false)
    }

    @Test func onlyAnotherUsableLinkIsAHandover() {
        let wifi = path(wifi: true)
        #expect(PlaybackConnectivityPolicy.isHandover(from: wifi, to: path(cellular: true)))
        #expect(PlaybackConnectivityPolicy.isHandover(from: path(online: false), to: wifi))
        #expect(!PlaybackConnectivityPolicy.isHandover(from: wifi, to: path(online: false)))
        #expect(!PlaybackConnectivityPolicy.isHandover(from: nil, to: wifi))
        #expect(!PlaybackConnectivityPolicy.isHandover(from: wifi, to: wifi))
    }

    @Test func aStallAfterAHandoverIsRetriedSoonerExceptOnAirPlay() {
        let normal = StreamContinuityPolicy.stallThreshold(externalPlayback: false)
        #expect(PlaybackConnectivityPolicy.stallThreshold(externalPlayback: false, sinceHandover: nil) == normal)
        #expect(PlaybackConnectivityPolicy.stallThreshold(externalPlayback: false, sinceHandover: 3) < normal)
        #expect(PlaybackConnectivityPolicy.stallThreshold(externalPlayback: false, sinceHandover: 600) == normal)
        #expect(PlaybackConnectivityPolicy.stallThreshold(externalPlayback: true, sinceHandover: 3)
            == StreamContinuityPolicy.stallThreshold(externalPlayback: true))
    }

    @Test func onlyConnectionFailuresAreWaitedOut() {
        let network = PlaybackFailure.classify(URLError(.networkConnectionLost))
        let denied = PlaybackFailure.classify(nil, httpStatus: 401)
        let offline = PlaybackFailure.classify(LumaError.offlineUnavailable(songId: "s"))
        #expect(PlaybackConnectivityPolicy.canWaitOut(network, serverUsable: false, sinceHandover: nil))
        #expect(PlaybackConnectivityPolicy.canWaitOut(network, serverUsable: true, sinceHandover: 2))
        #expect(!PlaybackConnectivityPolicy.canWaitOut(network, serverUsable: true, sinceHandover: nil))
        #expect(PlaybackConnectivityPolicy.canWaitOut(offline, serverUsable: false, sinceHandover: nil))
        #expect(!PlaybackConnectivityPolicy.canWaitOut(offline, serverUsable: true, sinceHandover: 2))
        #expect(!PlaybackConnectivityPolicy.canWaitOut(denied, serverUsable: false, sinceHandover: 2))
    }

    @Test func losingTheNetworkKeepsSongAndPositionInsteadOfFailing() async throws {
        let f = try PlaybackFixture()
        await f.player.installRemoteSource()
        f.container.serverState.isOnline = false
        let context = await f.player.playbackContext
        let held = await f.player.holdForConnectivity(.classify(URLError(.networkConnectionLost)),
                                                      context: context, position: 60)
        #expect(held)
        #expect(f.container.playerState.currentTrack?.id == f.track.id)
        #expect(f.container.playerState.position == 60)
        #expect(f.container.playerState.playbackState.hasPlaybackIntent)
        // A duplicate report is absorbed rather than starting a second wait.
        let again = await f.player.holdForConnectivity(.classify(URLError(.timedOut)), context: context, position: 61)
        #expect(again)
        #expect(f.container.playerState.position == 60)
        await f.player.stop()
        #expect(await f.player.connectivityTask == nil)
    }

    @Test func aReachableServerFailureIsNotHeld() async throws {
        let f = try PlaybackFixture()
        await f.player.installRemoteSource()
        let context = await f.player.playbackContext
        let held = await f.player.holdForConnectivity(.classify(URLError(.badServerResponse)),
                                                      context: context, position: 60)
        #expect(!held)
        await f.player.stop()
    }
}
