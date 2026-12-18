// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Accelerate
import AVFoundation
import Foundation

/// Musical key measured from the track's chroma, with an explicit confidence.
///
/// The key is a heuristic estimate, not a claim that Apple Music's `audio-analysis`
/// document reports the same value. It exists so a transition planner can avoid a
/// deliberately dissonant overlap and fall back to a plain fade when the estimate is weak.
nonisolated struct AutoMixKey: Codable, Equatable, Sendable {
    /// Pitch class of the tonic, 0 = C … 11 = B.
    let tonic: Int
    let isMinor: Bool
    /// Margin of the winning key profile over the runner-up, 0…1.
    let confidence: Double

    static let noteNames = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]

    var name: String {
        let note = Self.noteNames[((tonic % 12) + 12) % 12]
        return "\(note) \(isMinor ? "minor" : "major")"
    }

    /// Camelot wheel code. Major keys are B, minor keys are A.
    var camelot: String {
        // C major = 8B, A minor = 8A; both rise by a fifth per step.
        let major = ["8B", "3B", "10B", "5B", "12B", "7B", "2B", "9B", "4B", "11B", "6B", "1B"]
        let minor = ["5A", "12A", "7A", "2A", "9A", "4A", "11A", "6A", "1A", "8A", "3A", "10A"]
        return isMinor ? minor[((tonic % 12) + 12) % 12] : major[((tonic % 12) + 12) % 12]
    }

    /// Camelot distance: 0 = same key, 1 = neighbouring key on the wheel. `nil` when the
    /// two estimates do not both carry enough confidence to make the comparison meaningful.
    static func camelotDistance(_ lhs: AutoMixKey, _ rhs: AutoMixKey, minimumConfidence: Double = 0.35) -> Int? {
        guard lhs.confidence >= minimumConfidence, rhs.confidence >= minimumConfidence else { return nil }
        func number(_ code: String) -> Int? { Int(code.dropLast()) }
        let a = lhs.camelot, b = rhs.camelot
        guard let an = number(a), let bn = number(b) else { return nil }
        let wheel = 12
        let difference = abs(an - bn)
        let steps = min(difference, wheel - difference)
        // Same number, different side (8A/8B) is a relative major/minor: one step.
        return a.last == b.last ? steps : steps + 1
    }
}

nonisolated struct AutoMixDownbeat: Codable, Equatable, Sendable {
    /// Time of the first downbeat in the analysed timeline.
    let phaseSeconds: Double
    let beatsPerBar: Int
    /// Margin of the winning bar phase over the runner-up, 0…1.
    let confidence: Double
}

nonisolated struct AutoMixSection: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case intro
        case main
        case breakdown
        case outro
    }

    let start: Double
    let end: Double
    let kind: Kind
    let energyDB: Float
}

/// Full-track features used by the AutoMix planner.
///
/// The analysis is deliberately separate from `TrackEnvelope`: that type reads only the
/// first and last 16 s for a crossfade boundary, while a transition planner needs the
/// whole track's beat grid, key and energy curve. Every optional value here means
/// "not measured or not reliable", never zero.
nonisolated struct AutoMixAnalysis: Codable, Equatable, Sendable {
    let duration: Double
    let analyzedSeconds: Double
    let sampleRate: Double
    let tempo: TempoEstimate?
    let downbeat: AutoMixDownbeat?
    let key: AutoMixKey?
    /// dBFS RMS per 0.5 s window, in time order.
    let energyDB: [Float]
    /// 0…1 heuristic for a tonal vocal band; not source separation and not a claim about
    /// the actual vocal stem. Low confidence is expected on dense mixes.
    let vocalLikelihood: [Float]?
    let sections: [AutoMixSection]
    var beatGrid: [Double]? = nil
    var barGrid: [Double]? = nil
    var integratedLUFS: Float? = nil
    var peakDB: Float? = nil

    /// Energy in the final `seconds` of the track, or `nil` when that range was not analysed.
    func tailEnergyDB(seconds: Double = 8) -> Float? {
        guard !energyDB.isEmpty else { return nil }
        let count = max(1, Int((seconds / 0.5).rounded()))
        return mean(energyDB.suffix(count))
    }

    /// Energy in the first `seconds` of the track.
    func headEnergyDB(seconds: Double = 8) -> Float? {
        guard !energyDB.isEmpty else { return nil }
        let count = max(1, Int((seconds / 0.5).rounded()))
        return mean(energyDB.prefix(count))
    }

    private func mean(_ values: some Sequence<Float>) -> Float? {
        var total: Float = 0
        var count = 0
        for value in values where value.isFinite {
            total += value
            count += 1
        }
        return count > 0 ? total / Float(count) : nil
    }
}

nonisolated enum AutoMixAnalysisError: Error {
    case unsupportedFormat
    case emptyFile
    case noAudio
}

/// On-device full-track analysis. No model, no network, no private API.
///
/// Method:
/// 1. Decode the file in bounded blocks, mix to mono, and decimate only when the source
///    rate is above 48 kHz (a crude boxcar, adequate for the <5 kHz chroma band).
/// 2. Pool spectral rises by band, then search a tempo family and a locally
///    varying beat path. Compare repeating accent patterns for downbeats.
/// 4. Accumulate a 12-bin chroma with an FFT and correlate it with the Krumhansl–Kessler
///    major/minor profiles. The result is an estimate with a confidence margin.
/// 5. Derive a bounded intro/main/breakdown/outro description from the 0.5 s energy curve.
///
/// Everything is bounded: the whole track is never resident, the FFT is fixed at 4096,
/// and a caller can stop the task between decode blocks.
nonisolated enum AutoMixAnalyzer {
    static let windowSeconds: Double = 0.5
    static let maximumAnalysisSeconds: Double = 12 * 60
    private static let fftSize = 4096
    private static let fftHop = 2048
    private static let minimumKeyConfidence = 0.25
    private static let floorDB: Float = -70

    static func analyze(
        url: URL,
        maximumSeconds: Double = maximumAnalysisSeconds
    ) throws -> AutoMixAnalysis {
        guard url.isFileURL else { throw AutoMixAnalysisError.unsupportedFormat }
        let file = try AVAudioFile(forReading: url)
        return try analyze(file: file, maximumSeconds: maximumSeconds)
    }

    static func analyze(
        file: AVAudioFile,
        maximumSeconds: Double = maximumAnalysisSeconds
    ) throws -> AutoMixAnalysis {
        let sourceFormat = file.processingFormat
        let sourceRate = sourceFormat.sampleRate
        guard sourceRate.isFinite, sourceRate > 0, sourceFormat.channelCount > 0 else {
            throw AutoMixAnalysisError.unsupportedFormat
        }
        guard file.length > 0 else { throw AutoMixAnalysisError.emptyFile }

        let duration = Double(file.length) / sourceRate
        let limit = min(max(1, maximumSeconds), duration)
        let limitFrames = AVAudioFramePosition(limit * sourceRate)
        let sourceBlockFrames = AVAudioFrameCount(32_768 * max(1, Int((sourceRate / 48_000).rounded())))
        guard let sourceBuffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: sourceBlockFrames) else {
            throw AutoMixAnalysisError.unsupportedFormat
        }
        var position: AVAudioFramePosition = 0
        var mono = [Float](repeating: 0, count: Int(sourceBlockFrames))
        return try analyzeBlocks(sourceRate: sourceRate, duration: duration, limit: limit) { process in
            guard position < limitFrames else { return false }
            let request = AVAudioFrameCount(min(AVAudioFramePosition(sourceBlockFrames), limitFrames - position))
            try file.read(into: sourceBuffer, frameCount: request)
            let frames = Int(sourceBuffer.frameLength)
            guard frames > 0, let channels = sourceBuffer.floatChannelData else { return false }
            position += AVAudioFramePosition(frames)
            let channelCount = Int(sourceBuffer.format.channelCount)
            var peak: Float = 0
            mono.withUnsafeMutableBufferPointer { scratch in
                let destination = scratch.baseAddress!
                destination.update(from: channels[0], count: frames)
                for channel in 0..<channelCount {
                    var channelPeak: Float = 0
                    vDSP_maxmgv(channels[channel], 1, &channelPeak, vDSP_Length(frames))
                    if channelPeak.isFinite { peak = max(peak, channelPeak) }
                    if channel > 0 {
                        vDSP_vadd(destination, 1, channels[channel], 1, destination, 1, vDSP_Length(frames))
                    }
                }
                if channelCount > 1 {
                    var scale = 1 / Float(channelCount)
                    vDSP_vsmul(destination, 1, &scale, destination, 1, vDSP_Length(frames))
                }
            }
            process(mono.prefix(frames), peak)
            return true
        }
    }

    /// Decoder-owned remote PCM snapshots use the same feature extractor as local files.
    /// Timestamps in the result begin at the first sample of this window.
    static func analyze(samples: [Float], sampleRate: Double) throws -> AutoMixAnalysis {
        guard sampleRate.isFinite, sampleRate >= 8_000, sampleRate <= 384_000, !samples.isEmpty else {
            throw AutoMixAnalysisError.unsupportedFormat
        }
        let duration = Double(samples.count) / sampleRate
        let limit = min(duration, maximumAnalysisSeconds)
        let end = min(samples.count, Int(limit * sampleRate))
        var position = 0
        return try analyzeBlocks(sourceRate: sampleRate, duration: duration, limit: limit) { process in
            guard position < end else { return false }
            let next = min(end, position + 32_768)
            let block = samples[position..<next]
            let peak = block.reduce(Float.zero) { max($0, abs($1)) }
            process(block, peak)
            position = next
            return true
        }
    }

    private static func analyzeBlocks(
        sourceRate: Double, duration: Double, limit: Double,
        read: ((ArraySlice<Float>, Float) -> Void) throws -> Bool
    ) throws -> AutoMixAnalysis {
        let decimation = max(1, Int((sourceRate / 48_000).rounded()))
        let analysisRate = sourceRate / Double(decimation)
        guard let spectral = AutoMixSpectralFlux(sampleRate: analysisRate) else {
            throw AutoMixAnalysisError.unsupportedFormat
        }
        var rateRemainder = 0
        var rateSum: Float = 0
        var decimated: [Float] = []
        var fftPending: [Float] = []
        var energyPending: [Float] = []
        let energyFrames = max(1, Int((analysisRate * windowSeconds).rounded()))
        var energyDB: [Float] = []
        var vocalSum: [Double] = []
        var vocalCount: [Double] = []
        var chroma = [Double](repeating: 0, count: 12)
        var tonalFrames = 0
        var lowTimes: [Double] = []
        var lowPowers: [Double] = []
        var harmonicFrames: [SIMD16<Float>] = []
        var totalSamples = 0
        var peak: Float = 0

        let fftLog2 = vDSP_Length(log2(Double(fftSize)))
        guard let fftSetup = vDSP_create_fftsetup(fftLog2, FFTRadix(kFFTRadix2)) else {
            throw AutoMixAnalysisError.unsupportedFormat
        }
        defer { vDSP_destroy_fftsetup(fftSetup) }
        var hann = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&hann, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))

        var windowed = [Float](repeating: 0, count: fftSize)
        var real = [Float](repeating: 0, count: fftSize / 2)
        var imaginary = real
        var power = real
        let binWidth = analysisRate / Double(fftSize)
        let frequencies = (0..<(fftSize / 2)).map { Double($0) * binWidth }

        func processAnalysisSamples(_ values: ArraySlice<Float>) {
            guard !values.isEmpty else { return }
            totalSamples += values.count
            spectral.append(values)

            // 0.5 s energy windows.
            energyPending.append(contentsOf: values)
            while energyPending.count >= energyFrames {
                let window = energyPending[0..<energyFrames]
                energyDB.append(rmsDB(window))
                energyPending.removeFirst(energyFrames)
            }

            // Rolling FFT frames for chroma, low-band downbeat and the vocal proxy.
            fftPending.append(contentsOf: values)
            var read = 0
            while fftPending.count - read >= fftSize {
                let frame = fftPending[read..<(read + fftSize)]
                let frameStart = Double(totalSamples - fftPending.count + read) / analysisRate
                analyzeFrame(frame, startTime: frameStart, sampleRate: analysisRate,
                             setup: fftSetup, window: hann, frequencies: frequencies,
                             windowed: &windowed, real: &real, imaginary: &imaginary, power: &power,
                             chroma: &chroma, tonalFrames: &tonalFrames, lowTimes: &lowTimes, lowPowers: &lowPowers, harmonicFrames: &harmonicFrames,
                             vocalSum: &vocalSum, vocalCount: &vocalCount)
                read += fftHop
            }
            if read > 0 {
                fftPending.removeFirst(read)
            }
        }

        while true {
            try Task.checkCancellation()
            let hasBlock = try read { values, blockPeak in
                if blockPeak.isFinite { peak = max(peak, blockPeak) }
                guard decimation > 1 else {
                    processAnalysisSamples(values)
                    return
                }
                decimated.removeAll(keepingCapacity: true)
                for value in values {
                    rateSum += value
                    rateRemainder += 1
                    if rateRemainder == decimation {
                        decimated.append(rateSum / Float(decimation))
                        rateSum = 0
                        rateRemainder = 0
                    }
                }
                processAnalysisSamples(decimated[...])
            }
            if !hasBlock { break }
        }
        guard totalSamples > 0 else { throw AutoMixAnalysisError.noAudio }

        // A trailing energy window is still a measurement when it is long enough to matter.
        if energyPending.count >= max(1, energyFrames / 4) {
            energyDB.append(rmsDB(energyPending[...]))
        }

        let rhythm = try AutoMixRhythm.track(onsets: spectral.onsets, hop: spectral.hopSeconds(sampleRate: analysisRate))
        let downbeats = rhythm.flatMap { downbeatEstimate(rhythm: $0, lowTimes: lowTimes, lowPowers: lowPowers, harmonicFrames: harmonicFrames) }
        let key = tonalFrames >= max(4, lowTimes.count / 6) ? keyEstimate(chroma: chroma) : nil
        let analysed = Double(totalSamples) / analysisRate
        let vocal = vocalLikelihood(vocalSum: vocalSum, vocalCount: vocalCount,
                                    windowCount: energyDB.count)
        let sections = sections(energyDB: energyDB, duration: min(analysed, limit))

        return AutoMixAnalysis(
            duration: duration,
            analyzedSeconds: analysed,
            sampleRate: analysisRate,
            tempo: rhythm?.tempo,
            downbeat: downbeats?.estimate,
            key: key,
            energyDB: energyDB,
            vocalLikelihood: vocal,
            sections: sections,
            beatGrid: rhythm?.beats,
            barGrid: downbeats?.bars,
            peakDB: peak > 0 ? 20 * log10(peak) : nil
        )
    }

    // MARK: - FFT frame

    private static func analyzeFrame(
        _ frame: ArraySlice<Float>,
        startTime: Double,
        sampleRate: Double,
        setup: FFTSetup,
        window: [Float],
        frequencies: [Double],
        windowed: inout [Float],
        real: inout [Float],
        imaginary: inout [Float],
        power: inout [Float],
        chroma: inout [Double],
        tonalFrames: inout Int,
        lowTimes: inout [Double],
        lowPowers: inout [Double],
        harmonicFrames: inout [SIMD16<Float>],
        vocalSum: inout [Double],
        vocalCount: inout [Double]
    ) {
        frame.withUnsafeBufferPointer {
            vDSP_vmul($0.baseAddress!, 1, window, 1, &windowed, 1, vDSP_Length(fftSize))
        }
        real.withUnsafeMutableBufferPointer { realPointer in
            imaginary.withUnsafeMutableBufferPointer { imaginaryPointer in
                var split = DSPSplitComplex(realp: realPointer.baseAddress!,
                                            imagp: imaginaryPointer.baseAddress!)
                windowed.withUnsafeBytes { raw in
                    let complex = raw.bindMemory(to: DSPComplex.self)
                    vDSP_ctoz(complex.baseAddress!, 2, &split, 1, vDSP_Length(fftSize / 2))
                }
                vDSP_fft_zrip(setup, &split, 1, vDSP_Length(log2(Double(fftSize))), FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(fftSize / 2))
            }
        }

        var lowPower = 0.0
        var bandPower = 0.0
        var totalPower = 0.0
        var logMagnitude = 0.0
        var magnitudeSum = 0.0
        var magnitudeCount = 0

        let binWidth = sampleRate / Double(fftSize)
        let lastBin = min(power.count - 2, Int(8_000 / binWidth))
        var strongest: Float = 0, spectralPower: Float = 0
        power.withUnsafeBufferPointer {
            let first = $0.baseAddress!.advanced(by: 1)
            vDSP_maxv(first, 1, &strongest, vDSP_Length(lastBin))
            vDSP_sve(first, 1, &spectralPower, vDSP_Length(lastBin))
        }
        // Broad percussive bursts have peaks too. Collect pitch only when
        // a narrow partial carries enough of the energy in the frame.
        let tonal = strongest > 0 && strongest >= 0.085 * spectralPower
        var pitches = SIMD16<Float>.zero
        if tonal { tonalFrames += 1 }
        for bin in 1...lastBin {
            let frequency = frequencies[bin]
            let energy = Double(power[bin])
            if frequency < 150 { lowPower += energy }
            if frequency >= 80, frequency <= 8_000 {
                let magnitude = energy.squareRoot()
                totalPower += energy
                magnitudeSum += magnitude
                logMagnitude += log(magnitude + 1e-9)
                magnitudeCount += 1
                if frequency >= 300, frequency <= 3_400 { bandPower += energy }
            }
            // Interpolate a tonal peak between FFT bins before mapping to
            // semitones. This keeps bass peaks out of adjacent pitch classes.
            guard tonal, frequency >= 60, frequency <= 5_000, energy > Double(strongest) * 0.003,
                  power[bin] > power[bin - 1], power[bin] >= power[bin + 1] else { continue }
            let left = log(Double(power[bin - 1]) + 1e-12)
            let centre = log(energy + 1e-12)
            let right = log(Double(power[bin + 1]) + 1e-12)
            let curvature = left - 2 * centre + right
            let offset = curvature < -1e-9 ? min(0.5, max(-0.5, (left - right) / (2 * curvature))) : 0
            let peakHz = (Double(bin) + offset) * binWidth
            let midi = 69 + 12 * log2(peakHz / 440)
            let pitchClass = ((Int(midi.rounded()) % 12) + 12) % 12
            let weight = energy.squareRoot() * (1 + 2 / (1 + peakHz / 500))
            chroma[pitchClass] += weight
            pitches[pitchClass] += Float(weight)
        }

        let frameTime = startTime + Double(fftSize / 2) / sampleRate
        lowTimes.append(frameTime)
        lowPowers.append(lowPower)
        harmonicFrames.append(pitches)

        guard magnitudeCount > 0, totalPower > 0 else { return }
        let arithmetic = magnitudeSum / Double(magnitudeCount)
        let geometric = exp(logMagnitude / Double(magnitudeCount))
        let flatness = arithmetic > 0 ? min(1, max(0, geometric / arithmetic)) : 1
        let bandRatio = min(1, max(0, bandPower / totalPower))
        let vocal = bandRatio * (1 - flatness)
        let windowIndex = max(0, Int(frameTime / windowSeconds))
        if vocalSum.count <= windowIndex {
            let missing = windowIndex - vocalSum.count + 1
            vocalSum.append(contentsOf: repeatElement(0, count: missing))
            vocalCount.append(contentsOf: repeatElement(0, count: missing))
        }
        vocalSum[windowIndex] += vocal
        vocalCount[windowIndex] += 1
    }

    // MARK: - Downbeat / key / sections

    private static func downbeatEstimate(
        rhythm: AutoMixRhythm.Result,
        lowTimes: [Double], lowPowers: [Double], harmonicFrames: [SIMD16<Float>]
    ) -> (estimate: AutoMixDownbeat, bars: [Double])? {
        let beats = rhythm.beats
        guard beats.count >= 12, rhythm.phaseStability >= 0.64, lowTimes.count > 4,
              lowTimes.count == lowPowers.count else { return nil }
        // Group bass accents around the tracked beats. This follows local
        // tempo changes and allows triple metre when the accent repeats there.
        var cursor = 1
        let accents = beats.map { beat -> Double in
            while cursor < lowTimes.count, lowTimes[cursor] < beat - 0.045 { cursor += 1 }
            var peak = 0.0
            while cursor < lowTimes.count, lowTimes[cursor] <= beat + 0.095 {
                peak = max(peak, lowPowers[cursor] - lowPowers[cursor - 1])
                cursor += 1
            }
            return peak.squareRoot()
        }
        // Harmonic changes often mark a bar boundary even when bass attacks
        // are syncopated. Compare normalised pitch-class distributions over
        // successive beats, ignoring unpitched or silent intervals.
        var frameIndex = 0
        var previousPitches = SIMD16<Float>.zero
        let changes = beats.enumerated().map { index, beat -> Double in
            let period = index + 1 < beats.count ? beats[index + 1] - beat : rhythm.tempo.beatPeriod
            let end = beat + period * 0.85
            while frameIndex < lowTimes.count, lowTimes[frameIndex] < beat { frameIndex += 1 }
            var pitches = SIMD16<Float>.zero
            let firstFrame = frameIndex
            var pitchedFrameCount = 0
            while frameIndex < lowTimes.count, lowTimes[frameIndex] < end {
                pitches += harmonicFrames[frameIndex]
                if harmonicFrames[frameIndex].sum() > 0 { pitchedFrameCount += 1 }
                frameIndex += 1
            }
            // Isolated drum hits can have a pitch without establishing a chord.
            // Only compare beat intervals with sustained harmonic evidence.
            guard pitchedFrameCount >= 2, pitchedFrameCount * 2 >= frameIndex - firstFrame else {
                previousPitches = .zero
                return 0
            }
            let energy = pitches.sum()
            if energy > 0 { pitches /= energy }
            defer { previousPitches = pitches }
            guard energy > 0, previousPitches.sum() > 0 else { return 0 }
            return Double(((pitches - previousPitches) * (pitches - previousPitches)).sum()).squareRoot()
        }
        var leading: (meter: Int, offset: Int, score: Double, margin: Double)?
        for meter in [3, 4] {
            // Check both halves independently. One transient or the partial
            // last bar must not establish a metre for the whole window.
            let completeBars = accents.count / meter
            let split = completeBars / 2
            func strongest(in bars: Range<Int>) -> (offset: Int, score: Double, margin: Double)? {
                // Express each accent relative to its own bar. An unnormalised
                // log-power difference depends on recording gain and lets one
                // loud section dominate the choice of phase.
                var scores = [Double](repeating: 0, count: meter)
                for bar in bars {
                    let start = bar * meter
                    let span = accents[start..<(start + meter)]
                    guard let peak = span.max(), peak > 0 else { continue }
                    for offset in 0..<meter { scores[offset] += accents[start + offset] / peak + 2 * changes[start + offset] }
                }
                guard let offset = scores.indices.max(by: { scores[$0] < scores[$1] }) else { return nil }
                let score = scores[offset]
                let second = scores.enumerated().filter { $0.offset != offset }.map(\.element).max() ?? 0
                return (offset, score, score > 0 ? (score - second) / score : 0)
            }
            guard split >= 2, let first = strongest(in: 0..<split),
                  let last = strongest(in: split..<completeBars), first.offset == last.offset else { continue }
            // Each half must support the phase. A softer passage can have a
            // smaller margin even when it follows the same repeating accent.
            guard min(first.margin, last.margin) >= 0.08 else { continue }
            let margin = (first.margin * last.margin).squareRoot()
            if leading == nil || margin > leading!.margin {
                leading = (meter, first.offset, min(first.score, last.score), margin)
            }
        }
        guard let leading, leading.score > 0, leading.margin >= 0.08 else { return nil }
        let bars = stride(from: leading.offset, to: beats.count, by: leading.meter).map { beats[$0] }
        let estimate = AutoMixDownbeat(phaseSeconds: bars[0], beatsPerBar: leading.meter,
                                       confidence: min(1, leading.margin * rhythm.phaseStability))
        return (estimate, bars)
    }

    private static func keyEstimate(chroma: [Double]) -> AutoMixKey? {
        let total = chroma.reduce(0, +)
        guard total > 1e-9 else { return nil }
        let normalized = chroma.map { $0 / total }
        // A metronome, a single sustained tone or a broadband noise burst has no key.
        // Krumhansl correlation will still nominate one unless the chroma has enough
        // distinct pitch classes to make the question meaningful.
        let peak = normalized.max() ?? 0
        let activePitchClasses = normalized.filter { $0 >= max(0.04, peak * 0.18) }.count
        let entropy = -normalized.reduce(0.0) { $0 + ($1 > 0 ? $1 * log($1) : 0) } / log(12)
        // A broadband click/noise burst spreads across almost all pitch classes
        // (0.94 in the fixture) while a chord sits near 0.72–0.74. A diffuse chroma
        // cannot support a key label even when the profile correlation looks positive.
        guard activePitchClasses >= 3, entropy <= 0.85 else { return nil }
        let major = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
        let minor = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]
        var best = (tonic: 0, minor: false, score: -Double.infinity)
        var second = -Double.infinity
        for tonic in 0..<12 {
            for isMinor in [false, true] {
                let profile = isMinor ? minor : major
                let rotated = (0..<12).map { normalized[(tonic + $0) % 12] }
                let score = correlation(rotated, profile)
                if score > best.score {
                    second = best.score
                    best = (tonic, isMinor, score)
                } else if score > second {
                    second = score
                }
            }
        }
        guard best.score > 0.35, best.score.isFinite else { return nil }
        let margin = best.score - max(-1, second)
        let confidence = min(1, max(0, margin / 0.18))
        guard confidence >= minimumKeyConfidence else { return nil }
        return AutoMixKey(tonic: best.tonic, isMinor: best.minor, confidence: confidence)
    }

    private static func correlation(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        let am = a.reduce(0, +) / Double(a.count)
        let bm = b.reduce(0, +) / Double(b.count)
        var dot = 0.0, aa = 0.0, bb = 0.0
        for index in a.indices {
            let av = a[index] - am, bv = b[index] - bm
            dot += av * bv
            aa += av * av
            bb += bv * bv
        }
        guard aa > 0, bb > 0 else { return 0 }
        return dot / (aa.squareRoot() * bb.squareRoot())
    }

    private static func vocalLikelihood(vocalSum: [Double], vocalCount: [Double], windowCount: Int) -> [Float]? {
        guard windowCount > 0, !vocalSum.isEmpty else { return nil }
        return (0..<windowCount).map { index in
            guard index < vocalSum.count, index < vocalCount.count,
                  vocalCount[index] > 0 else { return 0 }
            return Float(min(1, max(0, vocalSum[index] / vocalCount[index] * 2)))
        }
    }

    private static func sections(energyDB: [Float], duration: Double) -> [AutoMixSection] {
        guard !energyDB.isEmpty, duration > 0 else { return [] }
        // Use sounded windows for the musical level. A long leading or
        // trailing silence must not lower the threshold into the noise floor.
        let levels = energyDB.filter { $0.isFinite && $0 > floorDB + 10 }.sorted()
        guard !levels.isEmpty else { return [] }
        let median = levels[levels.count / 2]
        let threshold = median - 6
        let window = windowSeconds
        func time(_ index: Int) -> Double { min(duration, Double(index) * window) }
        var sections: [AutoMixSection] = []

        let mainStart: Int
        if let first = energyDB.indices.first(where: { energyDB[$0] >= threshold }) {
            mainStart = first
        } else {
            mainStart = 0
        }
        if mainStart > 0 {
            sections.append(AutoMixSection(start: 0, end: time(mainStart), kind: .intro,
                                           energyDB: meanDB(energyDB[0..<mainStart])))
        }

        let lastAbove = energyDB.indices.last(where: { energyDB[$0] >= threshold }) ?? (energyDB.count - 1)
        let mainEnd = min(energyDB.count, lastAbove + 1)
        var cursor = mainStart
        var breakdown: (start: Int, end: Int)?
        var index = mainStart
        while index < mainEnd {
            if energyDB[index] < threshold - 4 {
                let start = index
                while index < mainEnd, energyDB[index] < threshold - 4 { index += 1 }
                if index - start >= Int(8 / window), (index - start) > (breakdown.map { $0.end - $0.start } ?? 0) {
                    breakdown = (start, index)
                }
            } else {
                index += 1
            }
        }
        if let breakdown {
            if breakdown.start > cursor {
                sections.append(AutoMixSection(start: time(cursor), end: time(breakdown.start),
                                               kind: .main, energyDB: meanDB(energyDB[cursor..<breakdown.start])))
            }
            sections.append(AutoMixSection(start: time(breakdown.start), end: time(breakdown.end),
                                           kind: .breakdown, energyDB: meanDB(energyDB[breakdown.start..<breakdown.end])))
            cursor = breakdown.end
        }
        if mainEnd > cursor {
            sections.append(AutoMixSection(start: time(cursor), end: time(mainEnd),
                                           kind: .main, energyDB: meanDB(energyDB[cursor..<mainEnd])))
        }
        if mainEnd < energyDB.count {
            sections.append(AutoMixSection(start: time(mainEnd), end: duration,
                                           kind: .outro, energyDB: meanDB(energyDB[mainEnd...])))
        }
        return sections
    }

    private static func meanDB(_ values: ArraySlice<Float>) -> Float {
        var total: Float = 0
        var count = 0
        for value in values where value.isFinite { total += value; count += 1 }
        return count > 0 ? total / Float(count) : Self.floorDB
    }

    private static func rmsDB(_ samples: ArraySlice<Float>) -> Float {
        var sum = 0.0
        for value in samples {
            let v = Double(value)
            if v.isFinite { sum += v * v }
        }
        guard sum > 0, !samples.isEmpty else { return Self.floorDB }
        return max(Self.floorDB,
                   Float(10 * log10(sum / Double(samples.count))))
    }
}
