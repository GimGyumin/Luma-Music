import AVFoundation
import QuartzCore
import Testing
@testable import Luma

extension DeviceTests {
    @Test func meterFollowsAVPlayerAudioAndDecaysOnSilence() async throws {
        let url = try AudioSignals.wav(seconds: 4) { $0 < 2 ? AudioSignals.sine(440, amplitude: 0.24)($0) : 0 }
        defer { try? FileManager.default.removeItem(at: url) }
        let budget = LumaPerformance.budget
        LumaPerformance.publish(.placeholder)
        let meter = PlaybackBeatMeter.shared
        let engine = AVPlayerPlaybackEngine()
        meter.setNativeSourceProvider(nil, clockProvider: { [weak engine] in engine?.analysisClock })
        meter.setEnabled(true)
        meter.retainUIListening(bass: true)
        defer {
            engine.stop()
            meter.releaseUIListening(bass: true)
            meter.setEnabled(false)
            meter.setNativeSourceProvider(nil)
            LumaPerformance.publish(budget)
        }
        engine.start(url: url, headers: [:], generation: 1, allowsAudioAnalysis: true)
        let identity = try #require(engine.playerIdentity)
        let heard = try await eventually { meter.level > 0.1 }
        let taps = engine.meters.values.map { "called \($0.processCount), forwarded \($0.forwardCount)" }
        try #require(heard, "input \(meter.input), progress \(engine.progress), taps \(taps)")
        let peak = meter.level
        engine.seek(to: 2.4)
        #expect(try await eventually { !engine.isSeeking && meter.level < peak * 0.25 })
        #expect(!engine.lastSeekFailed)
        #expect(engine.playerIdentity == identity)
    }

    @Test func crossfadeSettingOverlapsTheTwoTracks() async throws {
        let suite = "Luma.crossfade-test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = TrackTransitionSettings(defaults: defaults)
        settings.mode = .crossfade
        settings.crossfadeDuration = 1
        let streaming = AudioStreamingPlayerEngine()
        let fixture = try PlaybackFixture(playbackEngine: streaming, transitions: settings)
        let signal = AudioSignals.sine(440, amplitude: 0.2)
        let first = try AudioSignals.wav(seconds: 7, channels: 2, signal: signal)
        let second = try AudioSignals.wav(seconds: 7, channels: 2, signal: signal)
        defer { [first, second].forEach { try? FileManager.default.removeItem(at: $0) } }
        fixture.resolver.localSources = ["out": first, "in": second]
        fixture.container.playerState.repeatMode = .off
        // Original lossless quality blocks blending by design, so the stored choice must not decide this test.
        let quality = fixture.container.streamingSettings
        let stored = (quality.wifiFormat, quality.cellularFormat)
        defer { (quality.wifiFormat, quality.cellularFormat) = stored }
        quality.wifiFormat = .aac256
        quality.cellularFormat = .aac256
        try #require(!quality.blocksTrackBlending)
        await fixture.player.crossfadeSettingsDidChange()
        try await fixture.player.play(tracks: [
            DisplayableSong(id: "out", title: "Outgoing", duration: 7, audioFormat: "wav"),
            DisplayableSong(id: "in", title: "Incoming", duration: 7, audioFormat: "wav")
        ], startIndex: 0)
        var overlapped = false
        let advanced = try await eventually(within: 14) {
            overlapped = overlapped || streaming.isMixingTransition
            return fixture.container.playerState.currentIndex == 1
        }
        let head = streaming.overlappedHeadDuration(for: second)
        await fixture.player.stop()
        #expect(advanced && overlapped)
        #expect(abs(head - 1) < 1 / AudioSignals.rate)
    }

    @available(iOS 27.0, *)
    @Test func spotlightReturnsRecordsOnlyForTheirAccount() async throws {
        let suffix = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let writer = NativeSpotlightWriter(indexName: "Luma.Validation." + suffix)
        let server = UUID()
        let title = "Validation" + suffix
        let records = [SpotlightRecord(kind: .song, serverID: server, localID: "song", title: title),
                       SpotlightRecord(kind: .album, serverID: server, localID: "album", title: title)]
        do {
            try await writer.apply(upserts: records, deletions: [], scope: suffix, checkpoint: Data())
            var keys: [String] = []
            for _ in 0..<30 where keys.count < records.count {
                keys = try await SpotlightQueryAdapter.search(title, scope: suffix, limit: 10).keys
                if keys.count < records.count { try await Task.sleep(for: .milliseconds(500)) }
            }
            #expect(Set(keys) == Set(records.map(\.key)))
            let other = try await SpotlightQueryAdapter.search(title, scope: "other", limit: 10)
            #expect(other.keys.isEmpty)
        } catch {
            try? await writer.reset()
            throw error
        }
        try await writer.reset()
    }
}
