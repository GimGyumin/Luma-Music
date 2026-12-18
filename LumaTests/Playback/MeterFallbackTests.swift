import AVFoundation
import Testing
@testable import Luma

@MainActor
@Suite("Meter fallback", .serialized)
struct MeterFallbackTests {
    @Test func missingPCMShowsRestingBarsUntilARealFrameArrives() async throws {
        let budget = LumaPerformance.budget
        LumaPerformance.publish(.placeholder)
        let meter = PlaybackBeatMeter.shared
        meter.setNativeSourceProvider(nil)
        meter.setEnabled(true)
        meter.retainUIListening(waveform: true)
        defer {
            meter.releaseUIListening(waveform: true)
            meter.setEnabled(false)
            LumaPerformance.publish(budget)
        }
        #expect(try await eventually { meter.visualizationFallbackActive })
        #expect(meter.fallbackBands.allSatisfy { $0 == 0 } && meter.backgroundBass == 0)
        #expect(!meter.hasValidAnalysis)
        let silence = try AudioSignals.buffer(seconds: 0.05) { _ in 0 }
        #expect(try await eventually {
            PlaybackBeatMeter.enqueue(buffer: silence)
            return meter.hasValidAnalysis
        })
        #expect(meter.input == .pcm && !meter.visualizationFallbackActive && meter.spectrum == .zero)
        meter.resetForNewItem()
        #expect(!meter.hasValidAnalysis)
    }
}
