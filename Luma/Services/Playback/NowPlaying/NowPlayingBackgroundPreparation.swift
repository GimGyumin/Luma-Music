// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Metal
import Observation

/// Bounded startup work: shared page/player palette, restored artwork and one GPU renderer.
/// No audio engine is started and no library-wide textures are retained.
@Observable @MainActor
final class NowPlayingBackgroundPreparation {
    private(set) var isReady = false
    private var task: Task<Void, Never>?
    private var serverID: UUID?
    private var generation = 0

    func prepare(using container: AppContainer, refreshArtwork: Bool = false) async {
        let id = container.serverState.activeServer?.id
        if serverID != id { task?.cancel(); task = nil; isReady = false; serverID = id }
        if isReady && !refreshArtwork { return }
        if let task { await task.value; return }
        isReady = false
        generation &+= 1
        let requestGeneration = generation
        let job = Task { [weak self, weak container] in
            guard let container else { return }
            LumaFlowResources.shared.prepare()
            let saved = if let id { await container.sessionService.currentTrackForArtworkPreparation(accountID: id) } else { nil as DisplayableSong? }
            guard !Task.isCancelled, container.serverState.activeServer?.id == id else { return }
            let track = container.playerState.currentTrack ?? saved
            if let coverID = container.playbackCoverId(for: track) ?? track?.effectiveCoverArtId {
                _ = await AlbumCoverPreloadService.prepareTheme(for: coverID,
                    artworkImageCache: container.artworkImageCache,
                    dominantColorExtractor: container.dominantColorExtractor,
                    scope: id)
                if let image = await container.artworkImageCache.load(coverArtId: coverID, tier: .hero, allowNetwork: false),
                   !Task.isCancelled {
                    _ = await LumaFlowResources.shared.texture(for: image)
                }
            }
            guard !Task.isCancelled, container.serverState.activeServer?.id == id else { return }
            self?.isReady = true
        }
        task = job
        await job.value
        if generation == requestGeneration { task = nil }
    }
}
