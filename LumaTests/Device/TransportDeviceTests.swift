import AudioStreaming
import AVFoundation
import QuartzCore
import Testing
@testable import Luma

extension DeviceTests {
    @Test func pulsesLandOnAudibleAttacks() async throws {
        let url = try AudioSignals.wav(seconds: 5, signal: AudioSignals.kicks(in: 1..<4.2))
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
        var trigger: Double?
        var offsets: [Double] = []
        var lead = 0.0
        _ = try await eventually(within: 7) {
            lead = max(lead, meter.analysisLeadSeconds)
            if meter.pulse(at: CACurrentMediaTime()) > 0.001, let next = meter.triggerHostTime, next != trigger {
                trigger = next
                let media = engine.progress
                if (1...4).contains(media.rounded()) { offsets.append(media - media.rounded()) }
            }
            return engine.progress >= 4.4
        }
        let taps = engine.meters.values.map { "called \($0.processCount), forwarded \($0.forwardCount)" }
        #expect(offsets.count >= 3, "input \(meter.input), progress \(engine.progress), taps \(taps)")
        #expect(offsets.allSatisfy { $0 >= -0.06 && $0 <= 0.15 + lead })
        engine.pause()
        #expect(try await eventually { meter.analysisMediaTime == nil })
        #expect(meter.pulse(at: CACurrentMediaTime()) == 0)
        #expect(BassPulseAnalyzer.shared.pulsePower == 0)
    }

    @Test func gaplessAnalysisDecoderDrivesTheBassPulse() async throws {
        let url = try AudioSignals.wav(seconds: 6, signal: AudioSignals.kicks(in: 0.3..<5.5, frequency: 72))
        defer { try? FileManager.default.removeItem(at: url) }
        let budget = LumaPerformance.budget
        LumaPerformance.publish(.placeholder)
        let meter = PlaybackBeatMeter.shared
        let item = AVPlayerItem(asset: AVURLAsset(url: url))
        let start = CACurrentMediaTime()
        meter.setNativeSourceProvider(nil, analysisProvider: {
            NativePlaybackAnalysisSource(item: item, url: url, headers: [:],
                position: CACurrentMediaTime() - start, generation: 1, seekSequence: 0)
        }, clockProvider: {
            PlaybackAnalysisClock(position: CACurrentMediaTime() - start, hostTime: CACurrentMediaTime(),
                itemID: ObjectIdentifier(item), generation: 1, seekSequence: 0, playing: true)
        })
        meter.setEnabled(true)
        meter.retainUIListening(bass: true)
        var sawPulse = false
        let heard = try await eventually(within: 6) {
            sawPulse = sawPulse || BassPulseAnalyzer.shared.pulsePower > 0.05
            return sawPulse && meter.input == .pcm && meter.spectrum.bassRMS > 0.02
        }
        meter.releaseUIListening(bass: true)
        let released = meter.nativeAnalysisPlayer == nil
        meter.setEnabled(false)
        meter.setNativeSourceProvider(nil)
        LumaPerformance.publish(budget)
        #expect(heard && released)
    }

    @Test(arguments: [false, true])
    func preparedTrackStartsWithoutAnAudibleGap(native: Bool) async throws {
        let signal = AudioSignals.sine(440, amplitude: 0.2)
        let first = try AudioSignals.wav(seconds: 2.5, channels: 2, signal: signal)
        let second = try AudioSignals.wav(seconds: 2.5, channels: 2, signal: signal)
        defer { [first, second].forEach { try? FileManager.default.removeItem(at: $0) } }
        let engine: any PlaybackEngine = native ? AVPlayerPlaybackEngine() : AudioStreamingPlayerEngine()
        engine.volume = 0
        defer { engine.stop() }
        engine.play(url: first, headers: [:])
        try #require(try await eventually { engine.progress >= 0.2 })
        if let player = engine as? AVPlayerPlaybackEngine {
            #expect(player.prepareNext(url: second, headers: [:]))
        } else {
            engine.queue(url: second, headers: [:])
        }
        try #require(try await eventually { engine.progress >= 1.2 })
        let from = engine.progress
        let start = ProcessInfo.processInfo.systemUptime
        var previous = from
        var advanced = false
        try #require(try await eventually(within: 6) {
            if let player = engine as? AVPlayerPlaybackEngine {
                advanced = player.consumeQueuedTransition() || advanced
            } else if previous > 1.5, engine.progress < 1 {
                advanced = true
            }
            previous = engine.progress
            return advanced && previous >= 0.4
        })
        let lost = ProcessInfo.processInfo.systemUptime - start - (2.5 - from + engine.progress)
        #expect(lost < 0.08, "lost \(lost) s")
    }

    @Test func streamingEngineRecoversFromAFailedEntry() async throws {
        let url = try AudioSignals.wav(seconds: 2.5, channels: 2, signal: AudioSignals.sine(440, amplitude: 0.2))
        defer { try? FileManager.default.removeItem(at: url) }
        let engine = AudioStreamingPlayerEngine()
        engine.volume = 0
        defer { engine.stop() }
        engine.play(url: url.appendingPathExtension("missing"), headers: [:])
        try #require(try await eventually { engine.state == .error })
        for _ in 0..<3 {
            let previous = engine.playerIdentity
            engine.stop()
            engine.play(url: url, headers: [:])
            #expect(engine.playerIdentity != previous)
            #expect(try await eventually { engine.progress >= 0.1 && engine.state == .playing })
        }
    }
}
