// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

/// Orders the playable personal mixes in Home’s playlist shelf.
nonisolated enum PlaylistRecommendationPolicy {
    static let priority: [PersonalMixKind] = [
        .getUp, .heavyRotation, .essentials, .newMusic, .chill, .focus
    ]

    static func ordered(_ mixes: [PersonalMix]) -> [PersonalMix] {
        var byKind: [PersonalMixKind: PersonalMix] = [:]
        for mix in mixes where !mix.tracks.isEmpty {
            byKind[mix.kind] = mix
        }
        return priority.compactMap { byKind[$0] }
    }
}
