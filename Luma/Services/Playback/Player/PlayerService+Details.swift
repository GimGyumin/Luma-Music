// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import AVFAudio

extension PlayerService {
    /// Lyrics can ask for the audible timeline directly instead of waiting for the
    /// half-second UI progress publication after a lock-screen return.
    func currentPlaybackPosition() async -> TimeInterval? {
        let published = await MainActor.run { state.pendingSeekPosition ?? state.position }
        guard transport.permitsAudio, !transport.interrupted else { return published }
        guard await MainActor.run(body: { state.playbackState.hasPlaybackIntent }) else { return published }
        let engine = engineProgress()
        return max(published, engine)
    }

    func playbackDetails() async -> PlaybackDetails? {
        guard let currentSource else { return nil }
        let delivery = systemPlayback.isActive ? systemEngine.actualDeliveryFormat
            : (engine as? AudioStreamingPlayerEngine)?.actualDeliveryFormat
        var details = PlaybackDetails(source: currentSource, usesSystemPlayer: systemPlayback.isActive,
                                      actualCodec: delivery?.codec ?? (systemPlayback.isActive ? systemEngine.actualCodec : nil))
        details.replayGainStatus = playbackGain.status(capabilities: engineCapabilities)
        details.requestedGainDB = playbackGain.requestedDB
        details.appliedGainDB = engineCapabilities.appliedGainDB(requested: playbackGain.requestedDB)
        details.gainSource = playbackGain.source
        details.clippingPrevented = playbackGain.clippingPrevented
        if !systemPlayback.isActive, let streaming = engine as? AudioStreamingPlayerEngine {
            details.isMixingTracks = streaming.isMixingTransition
            details.incomingOverlapSeconds = streaming.overlappedHeadDuration(for: currentSource.url)
        }
        details.usesTransitionFallback = crossfadeConfig.mode.overlapsTracks && !engineCapabilities.supportsOverlappingCrossfade
        if crossfadeConfig.mode == .autoMix { details.lastAutoMix = lastAutoMixDecision }
        details.delivery = delivery
        if systemPlayback.isActive {
            details.streamObservation = await systemEngine.streamObservation()
        }
        let session = AVAudioSession.sharedInstance()
        let sampleRate = session.sampleRate
        if sampleRate.isFinite, sampleRate > 0 { details.audioSessionSampleRate = sampleRate }
        let track = await MainActor.run { state.currentTrack }
        // Classify the resolved variant that is actually playing, not only the catalogue row
        // the listener tapped. `mediaResolver` can substitute an Atmos/multichannel version
        // whose metadata lives on `currentSource.playbackSong`; using `state.currentTrack`
        // alone reported that stream as Stereo.
        let playing = currentSource.playbackSong ?? track
        details.spatialOutput = SpatialPlaybackStatus.classify(SpatialPlaybackStatus.Inputs(
            isSpatialSource: playing.map(AudioQualityClassifier.isSpatialOrMultichannel) ?? false,
            deliveredChannels: details.delivery?.channelCount,
            spatialAudioEnabled: session.currentRoute.outputs.contains(where: \.isSpatialAudioEnabled),
            supportsMultichannelContent: session.supportsMultichannelContent
        ))
        return details
    }
}
