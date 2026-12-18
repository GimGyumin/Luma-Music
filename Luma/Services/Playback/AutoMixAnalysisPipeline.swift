// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AVFoundation
import Foundation
#if canImport(MusicUnderstanding)
import MusicUnderstanding
#endif

nonisolated enum AutoMixAnalysisPipeline {
    static func analyze(url: URL) async -> AutoMixAnalysis? {
        #if canImport(MusicUnderstanding)
        if #available(iOS 27, macOS 27, *), let result = try? await systemAnalysis(url) { return result }
        #endif
        guard !Task.isCancelled else { return nil }
        return try? AutoMixAnalyzer.analyze(url: url)
    }

    #if canImport(MusicUnderstanding)
    @available(iOS 27, macOS 27, *)
    private static func systemAnalysis(_ url: URL) async throws -> AutoMixAnalysis? {
        let file = try AVAudioFile(forReading: url)
        let rate = file.processingFormat.sampleRate
        let duration = Double(file.length) / rate
        guard duration.isFinite, duration > 0, duration <= AutoMixAnalyzer.maximumAnalysisSeconds else { return nil }
        let session = try await MusicUnderstandingSession(asset: AVURLAsset(url: url))
        let result = try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await session.analyze(for: [.rhythm, .key, .structure, .loudness])
        } onCancel: {
            Task { await session.cancel() }
        }
        try Task.checkCancellation()
        guard let rhythm = result.rhythm, let bpm = rhythm.beatsPerMinute.map(Double.init),
              (55...180).contains(bpm), let loudness = result.loudness,
              loudness.integrated.value.isFinite else { return nil }
        let beats = rhythm.beats.map(\.seconds).filter { $0.isFinite && $0 >= 0 && $0 <= duration }.sorted()
        let bars = rhythm.bars.map(\.seconds).filter { $0.isFinite && $0 >= 0 && $0 <= duration }.sorted()
        guard let firstBeat = beats.first, beats.count >= 8 else { return nil }
        let period = 60 / bpm
        let errors = zip(beats, beats.dropFirst()).map { abs(($1 - $0) / period - 1) }
        let stability = Double(errors.count(where: { $0 <= 0.12 })) / Double(errors.count)
        guard stability >= 0.72 else { return nil }
        let tempo = TempoEstimate(bpm: bpm, confidence: stability, beatPhaseSeconds: firstBeat)
        let downbeat: AutoMixDownbeat? = if bars.count >= 2, let start = bars.first, let finish = bars.last {
            AutoMixDownbeat(phaseSeconds: start,
                beatsPerBar: min(8, max(2, Int(((finish - start) / (Double(bars.count - 1) * period)).rounded()))),
                confidence: stability)
        } else { nil }

        let timedEnergy = loudness.momentary.filter { $0.time.seconds.isFinite && $0.value.isFinite }
        guard !timedEnergy.isEmpty else { return nil }
        let bins = max(1, Int(ceil(duration / AutoMixAnalyzer.windowSeconds)))
        var totals = [Float](repeating: 0, count: bins), counts = [Int](repeating: 0, count: bins)
        for point in timedEnergy where point.time.seconds >= 0 && point.time.seconds < duration {
            let index = Int(point.time.seconds / AutoMixAnalyzer.windowSeconds)
            totals[index] += point.value
            counts[index] += 1
        }
        let energy = totals.indices.map { counts[$0] > 0 ? totals[$0] / Float(counts[$0]) : -70 }
        guard counts.count(where: { $0 > 0 }) * 4 >= bins * 3 else { return nil }
        let ranges = result.structure?.sections ?? []
        let sections = ranges.indices.compactMap { index -> AutoMixSection? in
            let range = ranges[index]
            let start = range.start.seconds
            let end = range.end.seconds
            guard start.isFinite, end.isFinite, start >= 0, start < end, start < duration else { return nil }
            let lower = min(bins - 1, Int(start / AutoMixAnalyzer.windowSeconds))
            let upper = min(bins, max(lower + 1, Int(min(duration, end) / AutoMixAnalyzer.windowSeconds)))
            let mean = energy[lower..<upper].reduce(0, +) / Float(upper - lower)
            let integrated = loudness.integrated.value
            let quiet = mean <= integrated - 3
            let kind: AutoMixSection.Kind = ranges.count > 1 && quiet
                ? (index == ranges.startIndex ? .intro : index == ranges.index(before: ranges.endIndex) ? .outro : .breakdown)
                : .main
            return AutoMixSection(start: start, end: min(end, duration), kind: kind, energyDB: mean)
        }
        let key = result.key?.ranges.max { $0.range.duration.seconds < $1.range.duration.seconds }.flatMap { range -> AutoMixKey? in
            let mode = range.value.mode.rawValue
            let confidence = min(1, range.range.duration.seconds / duration)
            guard confidence.isFinite, confidence >= 0.35, mode == "major" || mode == "minor" else { return nil }
            let notes = ["c": 0, "cSharp": 1, "dFlat": 1, "d": 2, "dSharp": 3, "eFlat": 3, "e": 4,
                         "f": 5, "fSharp": 6, "gFlat": 6, "g": 7, "gSharp": 8, "aFlat": 8, "a": 9,
                         "aSharp": 10, "bFlat": 10, "b": 11]
            guard let tonic = notes[range.value.tonic.rawValue] else { return nil }
            return AutoMixKey(tonic: tonic, isMinor: mode == "minor", confidence: confidence)
        }
        return AutoMixAnalysis(duration: duration, analyzedSeconds: duration, sampleRate: rate,
            tempo: tempo, downbeat: downbeat, key: key, energyDB: energy, vocalLikelihood: nil,
            sections: sections, beatGrid: beats, barGrid: bars, integratedLUFS: loudness.integrated.value,
            peakDB: loudness.peak.value.isFinite ? loudness.peak.value : nil)
    }
    #endif
}
