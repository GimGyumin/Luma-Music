// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// How a spatial (Atmos / multichannel) master reaches the audio output.
///
/// Public APIs cannot prove that an object renderer ran. `AVAudioSession` reports that spatial
/// audio is switched on for the current route and whether the route accepts multichannel content,
/// and the playing item's format description reports the channels the decoder produced. Those
/// separate "a spatial master is playing" from "the stereo downmix is playing"; none of them
/// observes the renderer itself, so an enabled route is reported as enabled-and-unverified rather
/// than as rendered.
nonisolated enum SpatialPlaybackOutput: String, Sendable, Equatable {
    /// Spatial audio is switched on for the current output route. The route setting is real; a
    /// running object renderer is not observable, and Spatialize Stereo upmixes plain stereo, so
    /// this is not proof that an object-based master was rendered.
    case enabledUnverified
    /// Discrete channels reach an output that accepts them.
    case multichannel
    /// A spatial master is playing, but the output receives stereo.
    case downmixed
    /// The master itself is stereo.
    case stereo
    /// A spatial master is playing and delivery is not known yet.
    case unknown

    var label: String {
        switch self {
        case .enabledUnverified: return "Spatial audio enabled (unverified)"
        case .multichannel: return "Multichannel output"
        case .downmixed: return "Spatial mix · stereo output"
        case .stereo: return "Stereo"
        case .unknown: return "Not verified"
        }
    }
}

nonisolated enum SpatialPlaybackStatus {
    struct Inputs: Sendable, Equatable {
        /// The classification of the *song* — Atmos, Dolby, or multichannel. Catalogue metadata,
        /// never a claim about the delivered stream.
        let isSpatialSource: Bool
        /// Channels in the decoded item, from `AudioDeliveryFormat`.
        let deliveredChannels: Int?
        /// `AVAudioSession.currentRoute` reports spatial audio enabled for the active output.
        let spatialAudioEnabled: Bool
        /// `AVAudioSession.supportsMultichannelContent` for the session configured for playback.
        let supportsMultichannelContent: Bool

        init(isSpatialSource: Bool, deliveredChannels: Int?, spatialAudioEnabled: Bool,
             supportsMultichannelContent: Bool) {
            self.isSpatialSource = isSpatialSource
            self.deliveredChannels = deliveredChannels
            self.spatialAudioEnabled = spatialAudioEnabled
            self.supportsMultichannelContent = supportsMultichannelContent
        }
    }

    static func classify(_ inputs: Inputs) -> SpatialPlaybackOutput {
        guard inputs.isSpatialSource else { return .stereo }
        if inputs.spatialAudioEnabled { return .enabledUnverified }
        guard let channels = inputs.deliveredChannels, channels > 0 else { return .unknown }
        guard channels > 2 else { return .downmixed }
        // More than two channels were decoded: they either reach a multichannel route or are
        // folded down before it.
        return inputs.supportsMultichannelContent ? .multichannel : .downmixed
    }
}
