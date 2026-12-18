// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
@testable import Luma

@Suite("Spatial audio delivery")
struct SpatialPlaybackStatusTests {

    private func classify(
        spatialSource: Bool,
        channels: Int?,
        spatialEnabled: Bool = false,
        multichannelContent: Bool = true
    ) -> SpatialPlaybackOutput {
        SpatialPlaybackStatus.classify(SpatialPlaybackStatus.Inputs(
            isSpatialSource: spatialSource,
            deliveredChannels: channels,
            spatialAudioEnabled: spatialEnabled,
            supportsMultichannelContent: multichannelContent
        ))
    }

    @Test("A stereo master is stereo whatever the route can do")
    func stereoMaster() {
        #expect(classify(spatialSource: false, channels: 2, spatialEnabled: true) == .stereo)
        #expect(classify(spatialSource: false, channels: nil) == .stereo)
    }

    @Test("An enabled route is reported as enabled, not as a verified render")
    func routeEnabled() {
        // The route reports spatial audio switched on; the object renderer is not observable, so
        // even a decoded multichannel master is described as unverified rather than rendered.
        #expect(classify(spatialSource: true, channels: 6, spatialEnabled: true) == .enabledUnverified)
        #expect(classify(spatialSource: true, channels: 2, spatialEnabled: true) == .enabledUnverified)
        #expect(SpatialPlaybackOutput.enabledUnverified.label == "Spatial audio enabled (unverified)")
    }

    @Test("A spatial master reduced to two channels is a downmix")
    func downmixed() {
        #expect(classify(spatialSource: true, channels: 2) == .downmixed)
        // A multichannel route that the session does not accept also ends in a fold-down.
        #expect(classify(spatialSource: true, channels: 6, multichannelContent: false) == .downmixed)
    }

    @Test("Discrete channels on a multichannel route are multichannel output")
    func multichannel() {
        #expect(classify(spatialSource: true, channels: 6) == .multichannel)
        #expect(classify(spatialSource: true, channels: 8) == .multichannel)
    }

    @Test("A spatial master with an unread delivery format is unverified, not stereo")
    func unknownDelivery() {
        #expect(classify(spatialSource: true, channels: nil) == .unknown)
        #expect(classify(spatialSource: true, channels: 0) == .unknown)
    }

    @Test("Every state has a label")
    func labels() {
        let all: [SpatialPlaybackOutput] = [.enabledUnverified, .multichannel, .downmixed, .stereo, .unknown]
        #expect(all.allSatisfy { !$0.label.isEmpty })
    }
}
