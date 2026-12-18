import AudioStreaming
import AVFoundation
import Testing
@testable import Luma

@MainActor
@Suite("Gapless transport state", .serialized)
struct GaplessTransportStateTests {
    private func tone() throws -> URL {
        try AudioSignals.wav(seconds: 2.5, channels: 2, signal: AudioSignals.sine(440, amplitude: 0.2))
    }

    @Test func idleStreamingEngineBuildsNoAudioGraph() {
        let engine = AudioStreamingPlayerEngine()
        let eq = AVAudioUnitEQ()
        engine.attach(node: eq)
        engine.volume = 0.25
        engine.pause(); engine.resume(); engine.seek(to: 1); engine.stop()
        engine.resetAfterMediaServicesReset()
        #expect(engine.playerIdentity == nil)
        #expect(engine.progress == 0 && engine.duration == 0 && !engine.isSeekable)
        #expect(engine.state == .stopped && engine.volume == 0.25)
        #expect(eq.engine == nil)
    }

    @Test func firstPlayInstallsDeferredNodesAndKeepsThePlayerWhenQueueing() throws {
        let url = try tone()
        defer { try? FileManager.default.removeItem(at: url) }
        let engine = AudioStreamingPlayerEngine()
        let eq = AVAudioUnitEQ()
        eq.globalGain = -6
        engine.attach(node: eq)
        engine.attach(node: eq)
        engine.volume = 0
        engine.play(url: url, headers: [:])
        defer { engine.stop() }
        let player = try #require(engine.playerIdentity)
        engine.queue(url: url, headers: [:])
        #expect(engine.playerIdentity == player)
        #expect(eq.engine != nil && eq.globalGain == -6 && engine.volume == 0)
    }

    @Test("Network and preference changes keep an armed native successor",
          arguments: ["wifiToCell", "cellToWiFi", "oneSecondLeft", "prefetched", "preference",
                      "losslessToAAC", "aacToLossless", "offlineCached", "flapping"])
    func armedSuccessorSurvives(_ event: String) async throws {
        let fixture = try PlaybackFixture()
        let wave = try tone()
        defer { try? FileManager.default.removeItem(at: wave) }
        let aac = LumaTestResources.fixture("Fixtures/SilentAAC.adts", sourceFile: #filePath)
        let current = event == "aacToLossless" ? aac : wave
        let upcoming = event == "losslessToAAC" ? aac : wave
        let song = DisplayableSong(id: "cached-next", title: "B", duration: 3)
        fixture.container.playerState.queue = [fixture.track, song]

        let settings = fixture.container.streamingSettings
        let saved = (settings.wifiFormat, settings.cellularFormat)
        defer { (settings.wifiFormat, settings.cellularFormat) = saved }
        (settings.wifiFormat, settings.cellularFormat) = (.flacOriginal, .aac256)

        let wifi = PlaybackNetworkPath(online: true, wifi: true, cellular: false, expensive: false, constrained: false)
        let cellular = PlaybackNetworkPath(online: true, wifi: false, cellular: true, expensive: true, constrained: false)
        let offline = PlaybackNetworkPath(online: false, wifi: false, cellular: false, expensive: false, constrained: false)
        let start = ["cellToWiFi", "aacToLossless"].contains(event) ? cellular : wifi
        fixture.container.serverState.playbackNetworkPath = start
        await fixture.player.handleNetworkPathChange(start)

        await fixture.player.installNativeSource(current)
        let native = fixture.player.systemEngine
        if event == "oneSecondLeft" {
            native.seek(to: 1.5)
            try #require(try await eventually { !native.isSeeking })
        }
        try #require(native.prepareNext(url: upcoming, headers: [:]))
        await fixture.player.armPreparedNext(song, source: .cached(upcoming))
        let identity = (native.playerIdentity, native.observedItemID, native.seekSequenceNumber)

        if event == "preference" { settings.wifiFormat = .aac128 }
        let paths: [PlaybackNetworkPath] = switch event {
        case "flapping": [cellular, offline, wifi, cellular, wifi]
        case "offlineCached": [offline]
        default: [start == wifi ? cellular : wifi]
        }
        for path in paths {
            fixture.container.serverState.playbackNetworkPath = path
            await fixture.player.handleNetworkPathChange(path)
            #expect(native.playerIdentity == identity.0 && native.observedItemID == identity.1)
            #expect(native.seekSequenceNumber == identity.2 && native.hasQueuedItem)
            #expect(await fixture.player.gaplessBridge.source?.url == upcoming)
        }
        #expect(fixture.resolver.resolveCount == 0)
        await fixture.player.stop()
    }
}
