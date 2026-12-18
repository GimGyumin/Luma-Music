// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
@testable import Luma

@Suite("Stream telemetry and underrun evidence")
struct StreamTelemetryTests {

    private func observation(
        stalls: Int = 0,
        bytes: Int64 = 3_000_000,
        seconds: Double = 4,
        observedKbps: Int? = nil
    ) -> MediaStreamObservation {
        MediaStreamObservation(observedBitRateKbps: observedKbps, indicatedBitRateKbps: nil,
                               numberOfStalls: stalls, mediaRequests: 2, bytesTransferred: bytes,
                               transferDuration: seconds, segmentsDownloaded: 0,
                               serverHost: "music.example.com")
    }

    @Test("Throughput is measured from bytes and active transfer time")
    func measuredThroughput() {
        // 3 MB in 4 s = 750 KB/s = 6 000 kbps
        #expect(observation().measuredKbps == 6_000)
    }

    @Test("An empty or sub-second transfer window is not a measurement")
    func unmeasurableTransfer() {
        #expect(observation(bytes: 0).measuredKbps == nil)
        #expect(observation(seconds: 0).measuredKbps == nil)
        #expect(observation(seconds: 0.5).measuredKbps == nil)
    }

    @Test("Bytes-and-time wins over the framework's segment figure")
    func throughputPreference() {
        var value = observation(observedKbps: 320)
        #expect(value.throughputKbps == 6_000)
        value = observation(bytes: 0, seconds: 0, observedKbps: 320)
        #expect(value.throughputKbps == 320)
    }

    @Test("Without a reading, the existing downgrade behaviour is kept")
    func noObservationKeepsBehaviour() {
        #expect(PlaybackUnderrunEvidence.permitsDowngrade(observation: nil, requiredKbps: 1_000))
    }

    @Test("A healthy link does not justify lowering quality after one stall")
    func healthyLinkBlocksDowngrade() {
        // 6 000 kbps measured for a 1 000 kbps stream: the bytes were arriving.
        let value = observation(stalls: 1)
        #expect(!PlaybackUnderrunEvidence.permitsDowngrade(observation: value, requiredKbps: 1_000))
        #expect(!PlaybackUnderrunEvidence.describesShortfall(observation: value, requiredKbps: 1_000))
    }

    @Test("Throughput below the stream's own bit rate justifies a downgrade")
    func shortfallPermitsDowngrade() {
        // 240 kB in 4 s = 480 kbps for a 1 411 kbps stream.
        let value = observation(stalls: 1, bytes: 240_000, seconds: 4)
        #expect(PlaybackUnderrunEvidence.permitsDowngrade(observation: value, requiredKbps: 1_411))
        #expect(PlaybackUnderrunEvidence.describesShortfall(observation: value, requiredKbps: 1_411))
    }

    @Test("A second stall outweighs a healthy-looking average")
    func repeatedStallPermitsDowngrade() {
        #expect(PlaybackUnderrunEvidence.permitsDowngrade(observation: observation(stalls: 2),
                                                          requiredKbps: 1_000))
        #expect(PlaybackUnderrunEvidence.permitsDowngrade(observation: observation(stalls: 5),
                                                          requiredKbps: 1_000))
    }

    @Test("A short transfer window cannot separate a slow link from a stalled server, so it does not downgrade")
    func shortWindowIsInconclusive() {
        // 30 kB in 1 s = 240 kbps looks like a shortfall for a 1 411 kbps stream, but one second
        // of transfer cannot tell a slow link from a server that had not started sending yet.
        let value = observation(stalls: 1, bytes: 30_000, seconds: 1)
        #expect(!PlaybackUnderrunEvidence.permitsDowngrade(observation: value, requiredKbps: 1_411))
        #expect(!PlaybackUnderrunEvidence.describesShortfall(observation: value, requiredKbps: 1_411))
    }

    @Test("A window with no throughput figure does not justify lowering quality")
    func unmeasuredWindowDoesNotDowngrade() {
        // A full-length window with no bytes and no framework figure: the access log exists but
        // says nothing usable, so it cannot be read as a shortfall.
        let value = observation(stalls: 1, bytes: 0, seconds: 4)
        #expect(!PlaybackUnderrunEvidence.permitsDowngrade(observation: value, requiredKbps: 1_411))
        #expect(!PlaybackUnderrunEvidence.describesShortfall(observation: value, requiredKbps: 1_411))
    }

    @Test("An unknown stream bit rate leaves the existing decision in place")
    func unknownRequiredRate() {
        #expect(PlaybackUnderrunEvidence.permitsDowngrade(observation: observation(stalls: 1), requiredKbps: nil))
        #expect(PlaybackUnderrunEvidence.permitsDowngrade(observation: observation(stalls: 1), requiredKbps: 0))
    }

    @Test("Transferred megabytes are for a diagnostics line only")
    func transferredSize() {
        #expect(observation(bytes: 2 * 1_024 * 1_024).transferredMegabytes == 2)
        #expect(observation(bytes: 0).transferredMegabytes == nil)
    }
}
