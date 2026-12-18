// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import UIKit

// MARK: - WARNING — do NOT read from ArtworkImageCache in CoverArtView.body
//
// ArtworkImageCache is @Observable. Any property access in a view's body creates
// an observation dependency on the WHOLE cache dictionary — not just the one key
// being read. When any cover arrives (i.e., cache[key] = image), every CoverArtView
// whose body observed the dictionary is invalidated and re-evaluated.
//
// With N history rows × M covers loading = N×M body re-evaluations. At 13 rows ×
// 13 covers = 169 redundant body calls on search open, cascading into parent list
// re-renders. Measured as ~20 consecutive SearchHistoryListView.body re-renders.
//
// The fix: never read artworkCache in CoverArtView.body. CoverArtLoadingSurface owns
// its own @State image and a .task that loads exactly one id. Only THAT
// view's body re-renders when its own @State changes — cache mutations for other ids
// are invisible to it.

/// Async cover art loader. Resolves via ArtworkImageCache (RAM → disk → network).
/// All remote requests pass through the shared cache and its network policy.
/// Use `CoverArtCard` in views — it wraps this with clip, shadow, and border handling.
///
/// - Parameters:
///   - size: Requested artwork size, used to select the shared decode tier
///           (`ArtworkTier.resolve`): `>= 480` → `.hero` (1200 px), `241…479` →
///           `.grid` (480 px), otherwise `.thumb` (240 px).
///   - tier: Optional explicit tier override. Pass `.hero` for detail-view hero images
///           whose pixel size is below 480 (e.g. macOS DetailHeroView at 280 px).
struct CoverArtView: View {
    let id: String
    let size: Int?
    var tier: ArtworkTier?
    var cornerRadius = CGFloat.zero
    var placeholderSystemImage = "music.note"
    var initialImage: PlatformImage?
    var contentMode: ContentMode = .fill
    /// When false, the artwork load is deferred (placeholder/initial image only) until it flips true —
    /// used to avoid firing artwork tasks for rows mounted but not yet visible (e.g. the inline queue at
    /// opacity 0). Defaults to true so every other call site is unchanged.
    var loadingEnabled = true
    /// Fill the proposed frame even when it is not square. Used by the
    /// full-bleed landscape sleeve, where the square cover is cropped to the
    /// viewport height instead of being letterboxed into a centered square.
    var fillsFrame: Bool = false
    /// Overrides the backing fill and image fade for detail heroes.
    var reveal: CoverArtReveal? = nil
    var placeholderTint: Color? = nil
    /// A verified external image that must replace the server cover for this surface.
    var overrideImage: PlatformImage? = nil
    /// The cover of the playing song: it does not wait behind other covers.
    var isPlaybackCover = false

    var body: some View {
        if let overrideImage {
            Image(platformImage: overrideImage)
                .resizable()
                .aspectRatio(contentMode: contentMode)
                .frame(maxWidth: fillsFrame ? .infinity : nil,
                       maxHeight: fillsFrame ? .infinity : nil)
                .clipped()
        } else {
            CoverArtLoadingSurface(configuration: self)
        }
    }
}

extension NSNotification.Name {
    static var lumaSceneBecameActive: Notification.Name {
        UIApplication.didBecomeActiveNotification
    }
}

struct CoverArtReveal {
    let placeholder: Color
    let artworkAnimation: Animation
}

// MARK: - Content

/// The part of `CoverArtView` that owns the load task and the image state for one cover id.
private struct CoverArtLoadingSurface: View {
    let id: String
    /// Decode tier: the caller's explicit choice, otherwise picked from the requested size.
    let resolvedTier: ArtworkTier
    let fallbackSymbol: String
    let contentMode: ContentMode
    let isLoadAllowed: Bool
    let fillsFrame: Bool
    let reveal: CoverArtReveal?
    let placeholderTint: Color?
    let isPlaybackCover: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appContainer) private var container
    @Environment(ArtworkImageCache.self) private var artworkCache: ArtworkImageCache?
    /// Global cover-refresh counter (UserDefaults-backed → reliably observed, no @Observable-in-body / optional-
    /// @Environment pitfalls). Bumped by PlaylistCoverManager on any cover change; folded into the load-task key
    /// so a cover change re-resolves the freshly-cached cover on EVERY surface (incl. Home Pinned).
    @AppStorage("coverArtUploadVersion") private var uploadVersion = 0
    @State private var shownImage: PlatformImage?
    @State private var originalRevision = 0
    /// The id whose image `shownImage` currently represents. A new cover id immediately
    /// hides the old image while its replacement is resolved.
    @State private var shownImageId: String?
    @State private var pendingAppearance: (id: String, color: Color)?
    @State private var unavailableId: String?
    /// A cover that ended without the requested image: skipped in the background,
    /// failed, or offline. Tried again when the app becomes active.
    @State private var needsRetry = false
    @State private var retryRevision = 0
    @State private var fadesInArtwork = false

    init(configuration spec: CoverArtView) {
        id = spec.id
        resolvedTier = spec.tier ?? ArtworkTier.resolve(requestedPixels: spec.size)
        fallbackSymbol = spec.placeholderSystemImage
        contentMode = spec.contentMode
        isLoadAllowed = spec.loadingEnabled
        fillsFrame = spec.fillsFrame
        reveal = spec.reveal
        placeholderTint = spec.placeholderTint
        isPlaybackCover = spec.isPlaybackCover
        _shownImage = State(initialValue: spec.initialImage)
        // A caller-provided image is its best guess for THIS id, so mark it displayed for `id`:
        // it is upgraded by the load step online, but kept (not cleared) when offline.
        _shownImageId = State(initialValue: spec.initialImage.map { _ in spec.id })
    }

    var body: some View {
        let visibleArtwork = shownImageId == id ? shownImage : nil
        ZStack {
            if let reveal {
                reveal.placeholder
            } else if visibleArtwork == nil {
                placeholderLayer
            }
            if let visibleArtwork {
                Image(platformImage: visibleArtwork)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            }
        }
        .animation(
            reduceMotion ? nil : (reveal?.artworkAnimation ?? (fadesInArtwork ? LumaContentReveal.animation : nil)),
            value: visibleArtwork != nil
        )
        .frame(maxWidth: fillsFrame ? .infinity : nil,
               maxHeight: fillsFrame ? .infinity : nil)
        .clipped()
        .contentShape(Rectangle())
        // Keyed on (loadingEnabled, id) so deferring/undeferring re-runs the load: a deferred row shows its
        // placeholder/initial image and fires NO artwork task until it becomes visible (loadingEnabled flips).
        .onReceive(NotificationCenter.default.publisher(for: .lumaSceneBecameActive)) { _ in
            if needsRetry { retryRevision &+= 1 }
        }
        .onReceive(NotificationCenter.default.publisher(for: OriginalArtwork.didInstall)) { note in
            if let installed = note.object as? String, ArtworkIdentity.key(installed) == ArtworkIdentity.key(id) {
                originalRevision &+= 1
            }
        }
        .task(id: "\(isLoadAllowed):\(id):\(resolvedTier.rawValue):\(uploadVersion):\(originalRevision):\(container?.serverState.isCellularConnection == true):\(container?.serverState.artworkNetworkRevision ?? 0):\(container?.serverState.accountRevision ?? 0):\(retryRevision)") {
            guard isLoadAllowed, let artworkCache else { return }
            unavailableId = nil
            needsRetry = false
            let wanted = resolvedTier
            let mayUseNetwork = container?.serverState.isOnline ?? true

            // Resolution runs against the current id only. The body shows a placeholder as
            // soon as the id changes, then swaps in a matching cached image when available.

            // 1. RAM hit for the requested tier. Sync read in .task (not body) — reads in task
            //    closures are not tracked by @Observable, so this creates no observation on the
            //    global cache dictionary.
            let memoryHit = artworkCache.cachedImage(for: id, tier: wanted)
            if let memoryHit {
                show(memoryHit, for: id)
            } else if shownImageId != id || shownImage == nil {
                pendingAppearance = artworkCache.preparedPalette(for: id).map { (id, $0.background) }
            }
            if let local = await artworkCache.loadPlainDiskCover(coverArtId: id, tier: wanted) {
                guard !Task.isCancelled else { return }
                show(local, for: id, animated: true)
                return
            }

            // 2. For hero artwork, paint any already-available thumbnail immediately, then keep
            //    resolving the requested tier. This makes the full player open with the same cover
            //    the mini player has already loaded instead of showing a skeleton while hero loads.
            if wanted != .thumb, memoryHit == nil {
                if let memoryThumb = artworkCache.cachedImage(for: id, tier: .thumb) {
                    show(memoryThumb, for: id)
                } else if let diskThumb = await artworkCache.load(coverArtId: id, tier: .thumb, allowNetwork: false) {
                    guard !Task.isCancelled else { return }
                    show(diskThumb, for: id, animated: true)
                }
            }

            // Resolve the requested tier before deciding whether a network upgrade is needed.
            if let local = await artworkCache.load(coverArtId: id, tier: wanted, allowNetwork: false) {
                guard !Task.isCancelled else { return }
                show(local, for: id, animated: true)
                return
            }
            // A thumbnail/initial image is only a first frame for a hero. Stopping here
            // left full-width album pages permanently enlarged from the 240px tier.
            if wanted == .thumb, shownImageId == id, shownImage != nil { return }

            // The player shows a mid-size cover while the full one downloads. The lock screen
            // asks for the same one, so both share a single request.
            if isPlaybackCover, wanted == .hero, shownImageId != id || shownImage == nil,
               let preview = await artworkCache.load(coverArtId: id, tier: .grid, allowNetwork: mayUseNetwork,
                                                     playbackPriority: true) {
                guard !Task.isCancelled else { return }
                show(preview, for: id, animated: true)
            }

            // 3. Tiered load (RAM → disk `{id}@{tier}` → optional network). Always go through the
            //    cache so disk decode is gated — never ungated ImageIO from this view.
            if let fetched = await artworkCache.loadVisibleArtwork(coverArtId: id, tier: wanted, allowNetwork: mayUseNetwork,
                                                                     playbackPriority: isPlaybackCover) {
                guard !Task.isCancelled else { return }
                show(fetched, for: id, animated: true)
                // A thumbnail standing in for a large cover is upgraded later.
                needsRetry = wanted != .thumb && artworkCache.cachedImage(for: id, tier: wanted) == nil
                if wanted == .thumb, placeholderTint != nil {
                    await artworkCache.preparePlaceholderColor(for: id, from: fetched)
                }
                return
            }

            // The image already on screen is correct for this id (a caller-provided initialImage,
            // an unchanged id, or the immediate thumb fallback) — keep it rather than clear it.
            needsRetry = true
            guard shownImageId != id else { return }

            // 4. Legacy plain-`id` offline download file — gated decode via the shared cache.
            if let legacyFile = await artworkCache.loadPlainDiskCover(coverArtId: id, tier: wanted) {
                guard !Task.isCancelled else { return }
                show(legacyFile, for: id, animated: true)
                return
            }
            guard !Task.isCancelled else { return }

            needsRetry = true
            // A missing image remains a placeholder. A separate AsyncImage request would
            // bypass shared coalescing, custom headers and the cellular restriction.
            shownImage = nil
            shownImageId = nil
            unavailableId = id
        }
    }

    /// Atomically swaps in a resolved image and records the id it belongs to.
    private func show(_ artwork: PlatformImage, for ownerId: String, animated: Bool = false) {
        let replacesSomethingElse = shownImageId != ownerId || shownImage == nil
        if replacesSomethingElse { fadesInArtwork = animated }
        shownImage = artwork
        shownImageId = ownerId
    }

    private var preparedPlaceholderColor: Color? {
        pendingAppearance?.id == id ? pendingAppearance?.color : nil
    }

    @Environment(\.colorScheme) private var colorScheme

    @ViewBuilder
    private var placeholderLayer: some View {
        if unavailableId == id && shownImageId != id {
            // Failed: the flat note square, with no sampled colour behind it.
            if fallbackSymbol == "music.note" {
                MusicPlaceholderArtwork()
            } else {
                MusicPlaceholderArtwork.background(colorScheme)
                    .overlay {
                        Image(systemName: fallbackSymbol)
                            .font(.title2)
                            .foregroundStyle(MusicPlaceholderArtwork.note(colorScheme))
                    }
            }
        } else {
            preparedPlaceholderColor ?? placeholderTint ?? Color.secondary.opacity(0.14)
        }
    }
}
