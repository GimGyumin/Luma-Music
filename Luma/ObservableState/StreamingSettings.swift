// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Observation
import Synchronization

nonisolated enum DolbyAtmosMode: String, CaseIterable, Sendable {
    case automatic
    case on
    case off

    func prefersAtmosVariant(routeSupportsSpatialAudio: Bool) -> Bool {
        self == .on || (self == .automatic && routeSupportsSpatialAudio)
    }
}

/// Server delivery method. Automatic chooses per source; explicit choices are preserved.
nonisolated enum JellyfinPlaybackRoute: String, CaseIterable, Sendable {
    case automatic
    case directPlay
    case universal
    case hls
    case originalFile
    case openSubsonic

    /// Jellyfin's Universal and HLS outputs are lossy conversions.
    var isLossyTranscoding: Bool { self == .universal || self == .hls }

    static func saved(_ raw: String?) -> JellyfinPlaybackRoute {
        raw.flatMap(Self.init(rawValue:)) ?? .automatic
    }
}

@Observable
@MainActor
final class StreamingSettings {
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var _jellyfinRoute: JellyfinPlaybackRoute
    @ObservationIgnored private var _wifiFormat: CacheFormat
    @ObservationIgnored private var _cellularFormat: CacheFormat
    @ObservationIgnored private var _downloadFormat: CacheFormat
    @ObservationIgnored private var _allowDolbyAtmosOverCellular: Bool
    @ObservationIgnored private nonisolated let atmosModeSnapshot: Mutex<DolbyAtmosMode>
    @ObservationIgnored private var _preferDolbyAtmosDownload: Bool
    @ObservationIgnored private var _losslessAudioEnabled: Bool

    nonisolated static let losslessAudioKey = "luma.streaming.losslessAudioEnabled"

    /// Keep each network's saved quality when temporarily disabling lossless delivery.
    var losslessAudioEnabled: Bool {
        get { access(keyPath: \.losslessAudioEnabled); return _losslessAudioEnabled }
        set {
            guard _losslessAudioEnabled != newValue else { return }
            withMutation(keyPath: \.losslessAudioEnabled) { _losslessAudioEnabled = newValue }
            adaptiveCeiling = nil
            defaults.set(newValue, forKey: Self.losslessAudioKey)
        }
    }

    nonisolated static func effectiveFormat(_ format: CacheFormat, losslessEnabled: Bool) -> CacheFormat {
        if !losslessEnabled, format == .matchStream || format.isLossless { return .aac256 }
        return format
    }

    nonisolated static func effectiveStreamingPreference(_ format: CacheFormat, losslessEnabled: Bool) -> CacheFormat {
        !losslessEnabled && format.isLossless ? .aac256 : format
    }

    var effectiveDownloadFormat: CacheFormat {
        Self.effectiveFormat(downloadFormat, losslessEnabled: losslessAudioEnabled)
    }

    var allowsWiFiLosslessUpgrade: Bool {
        guard losslessAudioEnabled else { return false }
        let format = formatForCurrentNetwork(isLimited: false)
        return format == .matchStream || format.isLossless
    }

    /// Hi-Res Lossless keeps every original at its own sample rate, which the
    /// blend cannot mix, so AutoMix and Crossfade are off while either network
    /// streams it (as in Music).
    var blocksTrackBlending: Bool {
        formatForCurrentNetwork(isLimited: false) == .flacOriginal
            || formatForCurrentNetwork(isLimited: true) == .flacOriginal
    }

    /// Universal and HLS cannot deliver the lossless quality that either network asks for.
    var blocksLossyTranscodingRoutes: Bool {
        formatForCurrentNetwork(isLimited: false).isLossless
            || formatForCurrentNetwork(isLimited: true).isLossless
    }

    /// The method used for requests. A blocked choice is kept and returns with a lossy quality.
    var effectiveJellyfinRoute: JellyfinPlaybackRoute {
        jellyfinRoute.isLossyTranscoding && blocksLossyTranscodingRoutes ? .automatic : jellyfinRoute
    }

    var dolbyAtmosMode: DolbyAtmosMode {
        get { access(keyPath: \.dolbyAtmosMode); return atmosModeSnapshot.withLock { $0 } }
        set {
            guard dolbyAtmosMode != newValue else { return }
            withMutation(keyPath: \.dolbyAtmosMode) { atmosModeSnapshot.withLock { $0 = newValue } }
            defaults.set(newValue.rawValue, forKey: Self.atmosModeKey)
        }
    }

    nonisolated var permitsSpatialAudio: Bool { atmosModeSnapshot.withLock { $0 != .off } }

    var preferDolbyAtmos: Bool {
        get { dolbyAtmosMode == .on }
        set { dolbyAtmosMode = newValue ? .on : .off }
    }
    /// Local Dolby files remain playable; this controls remote Dolby audio only.
    var allowDolbyAtmosOverCellular: Bool {
        get { access(keyPath: \.allowDolbyAtmosOverCellular); return _allowDolbyAtmosOverCellular }
        set {
            guard _allowDolbyAtmosOverCellular != newValue else { return }
            withMutation(keyPath: \.allowDolbyAtmosOverCellular) { _allowDolbyAtmosOverCellular = newValue }
            defaults.set(newValue, forKey: Self.atmosCellularKey)
        }
    }
    private static let atmosCellularKey = "luma.streaming.allowDolbyAtmosOverCellular"

    func allowsRemoteDolbyAtmos(isCellular: Bool) -> Bool {
        !isCellular || allowDolbyAtmosOverCellular
    }

    private static let atmosKey = "luma.streaming.preferDolbyAtmos"
    private static let atmosModeKey = "luma.streaming.dolbyAtmosMode"

    private static func savedAtmosMode(in defaults: UserDefaults) -> DolbyAtmosMode {
        if let raw = defaults.string(forKey: atmosModeKey), let mode = DolbyAtmosMode(rawValue: raw) { return mode }
        if let legacy = defaults.object(forKey: atmosKey) as? Bool { return legacy ? .on : .off }
        return .automatic
    }

    /// When enabled, automatic downloads and the "Download" action in the Now Playing
    /// menu prefer the Dolby Atmos variant of the current track when one is available.
    var preferDolbyAtmosDownload: Bool {
        get { access(keyPath: \.preferDolbyAtmosDownload); return _preferDolbyAtmosDownload }
        set {
            guard _preferDolbyAtmosDownload != newValue else { return }
            withMutation(keyPath: \.preferDolbyAtmosDownload) { _preferDolbyAtmosDownload = newValue }
            defaults.set(newValue, forKey: Self.atmosDownloadKey)
        }
    }
    private static let atmosDownloadKey = "luma.streaming.preferDolbyAtmosDownload"

    /// Session-only, never persisted: the quality ceiling the app fell back to after the engine
    /// re-buffered on a link that could not sustain the Automatic pick. Cleared when a fresh
    /// measurement shows a fast link again, so a new launch always starts optimistic.
    var adaptiveCeiling: CacheFormat? {
        didSet { adaptiveCeilingLearnedAt = adaptiveCeiling == nil ? nil : Date() }
    }
    private var adaptiveCeilingLearnedAt: Date?
    private var adaptiveNetworkWasLimited: Bool?

    /// A stall on another connection must not pin a recovered connection to AAC indefinitely.
    func currentAdaptiveCeiling(isLimited: Bool, now: Date = Date()) -> CacheFormat? {
        defer { adaptiveNetworkWasLimited = isLimited }
        if let previous = adaptiveNetworkWasLimited, previous != isLimited {
            adaptiveCeiling = nil
        }
        if let learned = adaptiveCeilingLearnedAt, now.timeIntervalSince(learned) >= StreamContinuityPolicy.ceilingLifetime {
            adaptiveCeiling = nil
        }
        return adaptiveCeiling
    }

    var wifiFormat: CacheFormat {
        get {
            access(keyPath: \.wifiFormat)
            return _wifiFormat
        }
        set {
            withMutation(keyPath: \.wifiFormat) { _wifiFormat = newValue }
            adaptiveCeiling = nil
            defaults.set(newValue.rawValue, forKey: Self.wifiKey)
        }
    }

    var cellularFormat: CacheFormat {
        get {
            access(keyPath: \.cellularFormat)
            return _cellularFormat
        }
        set {
            withMutation(keyPath: \.cellularFormat) { _cellularFormat = newValue }
            adaptiveCeiling = nil
            defaults.set(newValue.rawValue, forKey: Self.cellularKey)
        }
    }

    var downloadFormat: CacheFormat {
        get {
            access(keyPath: \.downloadFormat)
            return _downloadFormat
        }
        set {
            withMutation(keyPath: \.downloadFormat) { _downloadFormat = newValue }
            defaults.set(newValue.rawValue, forKey: Self.downloadKey)
        }
    }

    private static let wifiKey = "luma.streaming.wifi"
    private static let cellularKey = "luma.streaming.cellular"
    private static let downloadKey = "luma.streaming.download"

    private static let routeKey = "luma.streaming.jellyfinRoute"

    var jellyfinRoute: JellyfinPlaybackRoute {
        get {
            access(keyPath: \.jellyfinRoute)
            return _jellyfinRoute
        }
        set {
            withMutation(keyPath: \.jellyfinRoute) { _jellyfinRoute = newValue }
            adaptiveCeiling = nil
            defaults.set(newValue.rawValue, forKey: Self.routeKey)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        _losslessAudioEnabled = defaults.object(forKey: Self.losslessAudioKey) as? Bool ?? true
        _allowDolbyAtmosOverCellular = defaults.object(forKey: Self.atmosCellularKey) as? Bool ?? true
        atmosModeSnapshot = Mutex(Self.savedAtmosMode(in: defaults))
        _preferDolbyAtmosDownload = defaults.bool(forKey: Self.atmosDownloadKey)
        CacheFormat.migrateLegacyStoredValues(in: defaults)
        _jellyfinRoute = JellyfinPlaybackRoute.saved(defaults.string(forKey: Self.routeKey))
        let wifiRaw = defaults.string(forKey: Self.wifiKey)
        let cellRaw = defaults.string(forKey: Self.cellularKey)
        _wifiFormat = CacheFormat(rawValue: wifiRaw ?? "") ?? .matchStream
        _cellularFormat = CacheFormat(rawValue: cellRaw ?? "") ?? .matchStream
        let downloadRaw = defaults.string(forKey: Self.downloadKey)
        _downloadFormat = CacheFormat(rawValue: downloadRaw ?? "") ?? .matchStream
    }

    /// Stream format for the active network. A limited (metered or constrained) link uses the
    /// cellular quality so a throttled Wi-Fi connection is not silently handed the original
    /// bitstream. Automatic remains adaptive while the lossless switch is off.
    func formatForCurrentNetwork(isLimited: Bool) -> CacheFormat {
        Self.effectiveStreamingPreference(isLimited ? cellularFormat : wifiFormat, losslessEnabled: losslessAudioEnabled)
    }

    func adaptiveStreamingCeiling(isLimited: Bool) -> CacheFormat? {
        let learned = currentAdaptiveCeiling(isLimited: isLimited)
        guard !losslessAudioEnabled else { return learned }
        if let learned, AdaptiveQualityPolicy.qualityRank(learned) < AdaptiveQualityPolicy.qualityRank(.aac256) {
            return learned
        }
        return .aac256
    }

    func reloadFromDefaults() {
        losslessAudioEnabled = defaults.object(forKey: Self.losslessAudioKey) as? Bool ?? true
        allowDolbyAtmosOverCellular = defaults.object(forKey: Self.atmosCellularKey) as? Bool ?? true
        dolbyAtmosMode = Self.savedAtmosMode(in: defaults)
        preferDolbyAtmosDownload = defaults.bool(forKey: Self.atmosDownloadKey)
        CacheFormat.migrateLegacyStoredValues(in: defaults)
        jellyfinRoute = JellyfinPlaybackRoute.saved(defaults.string(forKey: Self.routeKey))
        let wifiRaw = defaults.string(forKey: Self.wifiKey)
        let cellRaw = defaults.string(forKey: Self.cellularKey)
        wifiFormat = CacheFormat(rawValue: wifiRaw ?? "") ?? .matchStream
        cellularFormat = CacheFormat(rawValue: cellRaw ?? "") ?? .matchStream
        let downloadRaw = defaults.string(forKey: Self.downloadKey)
        downloadFormat = CacheFormat(rawValue: downloadRaw ?? "") ?? .matchStream
    }
}
