import AVFoundation
import Testing
@testable import Luma

@Suite("Beat pulse signal path")
struct BeatPulseSignalTests {
    @Test func silenceHasNoEnergyAndToneDoes() throws {
        let silent = try AudioSignals.buffer(seconds: 0.1) { _ in 0 }
        let tone = try AudioSignals.buffer(seconds: 0.1, signal: AudioSignals.sine(440, amplitude: 0.24))
        #expect(PlaybackBeatMeter.bandEnergies(from: silent).allSatisfy { $0 == 0 })
        #expect(PlaybackBeatMeter.bandEnergies(from: tone).allSatisfy { abs($0 - Float(0.24 / 2.0.squareRoot())) < 0.01 })
    }

    @Test func onsetNeedsAnAudibleRiseAndIsRateLimited() {
        var detector = PlaybackOnsetDetector()
        var hit = PlaybackSpectrum.zero
        hit.bassRMS = 0.2; hit.rms = 0.2; hit.spectralFlux = 0.8
        #expect(detector.update(.zero, at: 0) == 0)
        #expect(detector.update(hit, at: 0.5) > 0)
        #expect(detector.update(hit, at: 0.55) == 0)
        #expect(detector.update(hit, at: 0.5) == 0)
    }

    @Test func envelopeRisesThenReturnsToRest() {
        var envelope = PlaybackBassEnvelope()
        envelope.trigger(strength: 0.6, at: 10)
        #expect(envelope.value(at: 10) == 0)
        #expect(abs(envelope.value(at: 10 + PlaybackBassEnvelope.attack) - 0.6) < 0.001)
        #expect(envelope.value(at: 10 + PlaybackBassEnvelope.attack + PlaybackBassEnvelope.release) == 0)
    }
}
