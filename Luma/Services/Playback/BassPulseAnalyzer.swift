// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.
//
// Independent bass-energy follower for the Now Playing background.
// Design: docs/BACKGROUND_ENGINE.md §Bass response.
//
// Input is the audible PCM that the playback meter already captures (no second
// decoder). Each 512-sample hop is low-passed with a 4th-order Butterworth
// (two RBJ-cookbook biquad sections via vDSP.Biquad), its energy is tracked in
// dB against an adaptive floor and peak, and a transient boost is added from
// the positive bass flux. The value is smoothed with separate attack/release
// time constants and queued at the hop's presentation time so the background
// moves when the sound is heard, not when it was decoded.

import Accelerate
import Foundation
import QuartzCore

nonisolated final class BassPulseAnalyzer: @unchecked Sendable {
    static let shared = BassPulseAnalyzer()

    // MARK: Design parameters
    /// Analysis hop. ~11.6 ms at 44.1 kHz: fine enough for kick drums.
    static let hopLength = 512
    /// Low-pass corner. Kick fundamentals and bass lines sit below ~150 Hz.
    static let cutoffHz: Double = 140
    /// Below this the music is treated as silent (no pulse from noise).
    static let silenceFloorDB: Float = -62
    /// Minimum dynamic range used for normalisation, so quiet songs don't pump.
    static let minimumRangeDB: Float = 10
    /// The floor follows quiet passages quickly and rises slowly.
    static let floorRiseSeconds: Float = 4.0
    /// The peak decays over a few bars so a loud drop doesn't mute later kicks.
    static let peakDecaySeconds: Float = 3.0
    /// Smoothing of the output: fast enough for a kick, slow enough not to flicker.
    static let attackSeconds: Float = 0.035
    static let releaseSeconds: Float = 0.20
    /// A rise of this many dB within one hop counts as a full transient.
    static let transientFullScaleDB: Float = 6
    /// Share of the whole signal that lies below the cutoff. Below the floor
    /// there is no real bass (a cymbal or voice onset only leaks through the
    /// filter); from the full mark the response is unattenuated.
    static let bassShareFloorDB: Float = -24
    static let bassShareFullDB: Float = -12
    /// The full-band level is held this long, so the filter's tail is not
    /// judged against the silence that follows a sound.
    static let broadbandReleaseSeconds: Float = 0.1
    /// With no PCM for this long the pulse fades out.
    static let staleSeconds: Double = 0.25

    private let lock = NSLock()
    private var sampleRate: Double = 0
    private var filter: vDSP.Biquad<Float>?
    private var mono = [Float](repeating: 0, count: hopLength)
    private var filtered = [Float](repeating: 0, count: hopLength)
    private var pending = 0
    private var floorDB: Float = -60
    private var peakDB: Float = -60
    private var previousDB: Float = -90
    private var broadbandEnergy: Float = 0
    private var value: Float = 0
    private var hopIndexInWindow = 0
    // Small presentation queue: (host time, value).
    private static let queueCapacity = 64
    private var queueTimes = [Double](repeating: 0, count: queueCapacity)
    private var queueValues = [Float](repeating: 0, count: queueCapacity)
    private var queueHead = 0
    private var queueCount = 0
    private var lastInputHostTime: Double = 0

    private init() {}

    /// Consume one window of de-interleaved Float PCM. `windowStartHostTime` is the
    /// host time at which the window's first sample is heard (if known).
    func processWindow(
        channelData: [UnsafePointer<Float>],
        frameCount: Int,
        sampleRate rate: Double,
        windowStartMediaTime: Double? = nil,
        windowStartHostTime: Double? = nil
    ) {
        guard frameCount > 0, !channelData.isEmpty, rate.isFinite, rate > 1000 else { return }
        lock.lock(); defer { lock.unlock() }
        if filter == nil || abs(sampleRate - rate) > 0.5 { configure(rate) }
        let start = windowStartHostTime ?? CACurrentMediaTime()
        lastInputHostTime = CACurrentMediaTime()
        let channels = min(channelData.count, 2)
        let gain = 1 / Float(channels)
        var frame = 0
        hopIndexInWindow = 0
        while frame < frameCount {
            let take = min(Self.hopLength - pending, frameCount - frame)
            for i in 0..<take {
                var sum: Float = 0
                for c in 0..<channels { sum += channelData[c][frame + i] }
                mono[pending + i] = sum * gain
            }
            pending += take
            frame += take
            if pending == Self.hopLength {
                let hostTime = start + Double(frame - Self.hopLength / 2) / sampleRate
                analyzeHop(hostTime: hostTime)
                pending = 0
            }
        }
    }

    /// The pulse (0…1) for what is audible now.
    var pulsePower: Float {
        lock.lock(); defer { lock.unlock() }
        let now = CACurrentMediaTime()
        if now - lastInputHostTime > Self.staleSeconds { return 0 }
        // Newest queued value whose presentation time has arrived.
        var result: Float = 0
        var found = false
        while queueCount > 0 {
            let index = queueHead
            guard queueTimes[index] <= now else { break }
            result = queueValues[index]
            found = true
            queueHead = (queueHead + 1) % Self.queueCapacity
            queueCount -= 1
        }
        if found { presented = result }
        return presented
    }
    private var presented: Float = 0

    /// Diagnostic snapshot for tests and logs.
    var debugSummary: String {
        lock.lock(); defer { lock.unlock() }
        return String(format: "rate=%.0f floor=%.1fdB peak=%.1fdB value=%.3f queued=%d",
                      sampleRate, floorDB, peakDB, value, queueCount)
    }

    func reset() {
        lock.lock(); defer { lock.unlock() }
        filter = nil
        sampleRate = 0
        pending = 0
        floorDB = -60
        peakDB = -60
        previousDB = -90
        broadbandEnergy = 0
        value = 0
        presented = 0
        queueHead = 0
        queueCount = 0
        lastInputHostTime = 0
    }

    // MARK: Internals (lock held)

    private func configure(_ rate: Double) {
        sampleRate = rate
        let section = Self.lowPassSection(cutoff: Self.cutoffHz, sampleRate: rate)
        filter = vDSP.Biquad(coefficients: section + section, channelCount: 1, sectionCount: 2,
                             ofType: Float.self)
        pending = 0
    }

    private func analyzeHop(hostTime: Double) {
        guard var biquad = filter else { return }
        biquad.apply(input: mono, output: &filtered)
        filter = biquad
        let energy = vDSP.meanSquare(filtered)
        let db = 10 * log10(max(energy, 1e-12))
        let dt = Float(Double(Self.hopLength) / sampleRate)
        broadbandEnergy = max(vDSP.meanSquare(mono), broadbandEnergy * exp(-dt / Self.broadbandReleaseSeconds))
        let shareDB = db - 10 * log10(max(broadbandEnergy, 1e-12))
        let bassShare = min(1, max(0, (shareDB - Self.bassShareFloorDB)
            / (Self.bassShareFullDB - Self.bassShareFloorDB)))

        // Adaptive floor and peak.
        if db < floorDB { floorDB = db } else { floorDB += (db - floorDB) * (dt / Self.floorRiseSeconds) }
        // Digital silence must not drag the floor to −120 dB, or the next quiet
        // bass note would read as a full-scale hit.
        floorDB = max(floorDB, Self.silenceFloorDB - 10)
        if db > peakDB { peakDB = db } else { peakDB += (db - peakDB) * (dt / Self.peakDecaySeconds) }

        var target: Float = 0
        if db > Self.silenceFloorDB {
            let range = max(peakDB - floorDB, Self.minimumRangeDB)
            let level = min(1, max(0, (db - floorDB - 2) / range))
            let flux = max(0, db - previousDB)
            let transient = min(1, flux / Self.transientFullScaleDB)
            // Level carries sustained bass; the transient adds a short kick accent.
            let raw = min(1, pow(level, 1.4) * 0.85 + transient * 0.55)
            // Soft compression keeps loud passages from saturating the response.
            target = bassShare * (1 - exp(-2.4 * raw)) / (1 - exp(-2.4))
        }
        previousDB = db

        let tau = target > value ? Self.attackSeconds : Self.releaseSeconds
        value += (target - value) * (1 - exp(-dt / tau))

        let index = (queueHead + queueCount) % Self.queueCapacity
        queueTimes[index] = hostTime
        queueValues[index] = value
        if queueCount < Self.queueCapacity { queueCount += 1 } else {
            queueHead = (queueHead + 1) % Self.queueCapacity
        }
    }

    /// Second-order Butterworth low-pass (Q = 1/√2) from the RBJ Audio EQ
    /// Cookbook. Returns [b0, b1, b2, a1, a2] normalised by a0, as vDSP expects.
    static func lowPassSection(cutoff: Double, sampleRate: Double) -> [Double] {
        let w0 = 2 * Double.pi * cutoff / sampleRate
        let alpha = sin(w0) / (2 * (1 / 2.0.squareRoot()))
        let cosw = cos(w0)
        let a0 = 1 + alpha
        let b0 = (1 - cosw) / 2 / a0
        let b1 = (1 - cosw) / a0
        let a1 = -2 * cosw / a0
        let a2 = (1 - alpha) / a0
        return [b0, b1, b0, a1, a2]
    }
}
