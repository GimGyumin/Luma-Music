import AVFoundation
import Testing

/// Synthetic mono/stereo signals, so audio tests need no bundled media.
nonisolated enum AudioSignals {
    static let rate = 44_100.0

    static func sine(_ frequency: Double, amplitude: Float) -> @Sendable (Double) -> Float {
        { amplitude * Float(sin(2 * .pi * frequency * $0)) }
    }

    /// One decaying low hit per second, inside `window`.
    static func kicks(in window: Range<Double>, frequency: Double = 94) -> @Sendable (Double) -> Float {
        { time in
            let age = time - floor(time)
            guard window.contains(time), age < 0.2 else { return 0 }
            return 0.55 * Float(sin(2 * .pi * frequency * time) * exp(-age / 0.06))
        }
    }

    static func buffer(seconds: Double, channels: AVAudioChannelCount = 1,
                       signal: (Double) -> Float) throws -> AVAudioPCMBuffer {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels))
        let frames = AVAudioFrameCount(rate * seconds)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let data = try #require(buffer.floatChannelData)
        for frame in 0..<Int(frames) {
            let sample = signal(Double(frame) / rate)
            for channel in 0..<Int(channels) { data[channel][frame] = sample }
        }
        return buffer
    }

    /// Writes a temporary WAV the caller deletes.
    static func wav(seconds: Double, channels: AVAudioChannelCount = 1,
                    signal: (Double) -> Float) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("signal-\(UUID()).wav")
        let pcm = try buffer(seconds: seconds, channels: channels, signal: signal)
        let file = try AVAudioFile(forWriting: url, settings: pcm.format.settings)
        try file.write(from: pcm)
        return url
    }

    /// Three seconds of stereo silence as Apple Lossless; the caller deletes it.
    static func silentALAC() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("luma-alac-\(UUID().uuidString).m4a")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 132_300))
        buffer.frameLength = buffer.frameCapacity
        for channel in 0..<2 {
            buffer.floatChannelData?[channel].initialize(repeating: 0, count: Int(buffer.frameLength))
        }
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatAppleLossless, AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 2, AVEncoderBitDepthHintKey: 16
        ])
        try file.write(from: buffer)
        return url
    }
}

/// Polls a condition instead of sleeping for a fixed time.
@MainActor
func eventually(within seconds: Double = 5, _ condition: () -> Bool) async throws -> Bool {
    let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
    while !condition() {
        if ContinuousClock.now >= deadline { return false }
        try await Task.sleep(for: .milliseconds(20))
    }
    return true
}
