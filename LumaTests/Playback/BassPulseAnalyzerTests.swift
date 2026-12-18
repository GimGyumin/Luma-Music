// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.

import Foundation
import QuartzCore
import Testing
@testable import Luma

@Suite("Bass pulse analyzer", .serialized)
struct BassPulseAnalyzerTests {
    private let rate = 44_100.0

    /// Feeds `seconds` of mono PCM whose first sample is audible "now".
    private func feed(_ analyzer: BassPulseAnalyzer, seconds: Double,
                      _ sample: (Double) -> Float) {
        let count = Int(seconds * rate)
        var buffer = [Float](repeating: 0, count: count)
        for i in 0..<count { buffer[i] = sample(Double(i) / rate) }
        // Presentation time in the past so every hop is due immediately.
        buffer.withUnsafeBufferPointer { pointer in
            analyzer.processWindow(channelData: [pointer.baseAddress!], frameCount: count, sampleRate: rate,
                                   windowStartHostTime: CACurrentMediaTime() - seconds - 0.01)
        }
    }

    @Test("Silence produces no pulse")
    func silence() {
        let analyzer = BassPulseAnalyzer.shared
        analyzer.reset()
        feed(analyzer, seconds: 1) { _ in 0 }
        #expect(analyzer.pulsePower == 0)
    }

    @Test("A 50 Hz kick pattern drives the pulse; a 2 kHz tone of equal level barely does")
    func bassSelectivity() {
        let analyzer = BassPulseAnalyzer.shared
        // Four-on-the-floor kicks at 120 BPM: a decaying 50 Hz burst every 0.5 s.
        analyzer.reset()
        var kickPeak: Float = 0
        for beat in 0..<8 {
            feed(analyzer, seconds: 0.08) { t in Float(0.8 * exp(-t * 30) * sin(2 * .pi * 50 * t)) }
            if beat > 2 { kickPeak = max(kickPeak, analyzer.pulsePower) }
            feed(analyzer, seconds: 0.42) { _ in 0 }
        }
        // Same bursts at 2 kHz: above the 140 Hz low-pass, so mostly rejected.
        analyzer.reset()
        var treblePeak: Float = 0
        for beat in 0..<8 {
            feed(analyzer, seconds: 0.08) { t in Float(0.8 * exp(-t * 30) * sin(2 * .pi * 2000 * t)) }
            if beat > 2 { treblePeak = max(treblePeak, analyzer.pulsePower) }
            feed(analyzer, seconds: 0.42) { _ in 0 }
        }
        #expect(kickPeak > 0.3)
        #expect(treblePeak < kickPeak * 0.35)
    }

    @Test("A kick under a loud high tone still drives a strong pulse")
    func kickUnderTreble() {
        let analyzer = BassPulseAnalyzer.shared
        analyzer.reset()
        var peak: Float = 0
        for beat in 0..<8 {
            feed(analyzer, seconds: 0.08) { t in
                Float(0.5 * exp(-t * 30) * sin(2 * .pi * 50 * t) + 0.3 * sin(2 * .pi * 3000 * t))
            }
            if beat > 2 { peak = max(peak, analyzer.pulsePower) }
            feed(analyzer, seconds: 0.42) { t in Float(0.3 * sin(2 * .pi * 3000 * t)) }
        }
        #expect(peak > 0.5)
    }

    @Test("Output is bounded and the release falls after the kick")
    func boundedAndReleases() {
        let analyzer = BassPulseAnalyzer.shared
        analyzer.reset()
        feed(analyzer, seconds: 2) { t in Float(0.95 * sin(2 * .pi * 60 * t)) }
        let sustained = analyzer.pulsePower
        #expect(sustained >= 0 && sustained <= 1)
        feed(analyzer, seconds: 0.08) { t in Float(0.9 * exp(-t * 30) * sin(2 * .pi * 55 * t)) }
        let atKick = analyzer.pulsePower
        feed(analyzer, seconds: 0.6) { _ in 0 }
        let after = analyzer.pulsePower
        #expect(atKick <= 1)
        #expect(after < atKick)
    }

    @Test("Stale input decays to zero instead of freezing on the last value")
    func stale() async throws {
        let analyzer = BassPulseAnalyzer.shared
        analyzer.reset()
        feed(analyzer, seconds: 0.5) { t in Float(0.8 * sin(2 * .pi * 55 * t)) }
        try await Task.sleep(for: .milliseconds(Int(BassPulseAnalyzer.staleSeconds * 1000) + 120))
        #expect(analyzer.pulsePower == 0)
    }

    @Test("Biquad section matches the RBJ low-pass at DC (unity gain)")
    func lowPassDCGain() {
        let c = BassPulseAnalyzer.lowPassSection(cutoff: 140, sampleRate: rate)
        // H(1) = (b0+b1+b2)/(1+a1+a2)
        let gain = (c[0] + c[1] + c[2]) / (1 + c[3] + c[4])
        #expect(abs(gain - 1) < 1e-9)
    }
}
