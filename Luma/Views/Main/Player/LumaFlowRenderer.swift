// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.
//
// Luma Flow background renderer — independent implementation.
// Design notes and power policy: docs/BACKGROUND_ENGINE.md.

import Metal
import MetalKit
import MetalPerformanceShaders
import QuartzCore
import CoreGraphics
import UIKit

// MARK: - Shared motion clock

/// One clock for every player surface. Now Playing, lyrics and queue all read
/// it, so switching pages (or recreating the Metal view) continues the same
/// motion phase instead of restarting the animation.
@MainActor
final class LumaFlowClock {
    static let shared = LumaFlowClock()
    private var accumulated: Double = 0
    private var runningSince: Double?
    /// Several views can overlap during a page transition; the clock runs while
    /// any of them is animating.
    private var owners: Set<ObjectIdentifier> = []

    func setRunning(_ running: Bool, owner: AnyObject, now: Double = CACurrentMediaTime()) {
        if running { owners.insert(ObjectIdentifier(owner)) } else { owners.remove(ObjectIdentifier(owner)) }
        if !owners.isEmpty, runningSince == nil { runningSince = now }
        if owners.isEmpty, let since = runningSince {
            accumulated += now - since
            runningSince = nil
        }
    }

    func time(now: Double = CACurrentMediaTime()) -> Double {
        accumulated + (runningSince.map { now - $0 } ?? 0)
    }
}

// MARK: - GPU resources shared across views

/// Must match `FlowUniforms` in LumaFlowBackground.metal.
struct FlowUniforms {
    var time: Float
    var aspect: Float
    var pulse: Float
    var crossfade: Float
    var scrim: Float
    var satBoost: Float
    var satCut: Float
    var warp: Float
    var overscan: Float
}

/// Pipelines and prepared artwork textures. Pipelines are compiled once per
/// process; artwork is uploaded once per image and kept in a small cache, so a
/// page change never re-analyses or re-uploads the cover.
@MainActor
final class LumaFlowResources {
    static let shared = LumaFlowResources()

    /// Artwork is sampled through a heavy blur; 96 px is plenty and costs ~36 KB.
    nonisolated static let artworkSide = 96
    /// Pulls every pixel toward the cover's mean so black or white areas become
    /// soft shade and light instead of hard blobs. 1 = untouched.
    nonisolated static let artworkContrast: Double = 0.65

    let device: MTLDevice?
    private(set) var compose: MTLRenderPipelineState?
    private(set) var present: MTLRenderPipelineState?
    private(set) var queue: MTLCommandQueue?
    /// The source is held weakly: retaining it kept up to four decoded 1200 px
    /// hero images (≈5.8 MB each) alive for a 36 KB texture. A weak reference
    /// still guards against ObjectIdentifier reuse — an entry whose image has
    /// been freed, or whose slot now belongs to another image, is a miss.
    private final class Entry {
        weak var image: PlatformImage?
        let texture: MTLTexture
        init(image: PlatformImage, texture: MTLTexture) {
            self.image = image
            self.texture = texture
        }
    }
    private var textures: [ObjectIdentifier: Entry] = [:]
    private var textureOrder: [ObjectIdentifier] = []
    private var inFlight: [ObjectIdentifier: Task<MTLTexture?, Never>] = [:]

    private init() {
        device = MTLCreateSystemDefaultDevice()
    }

    /// Compiles the pipelines. Safe to call repeatedly.
    @discardableResult
    func prepare(colorPixelFormat: MTLPixelFormat = .bgra8Unorm) -> Bool {
        guard let device else { return false }
        if compose != nil, present != nil, queue != nil { return true }
        guard let library = device.makeDefaultLibrary() else { return false }
        let composeDescriptor = MTLRenderPipelineDescriptor()
        composeDescriptor.vertexFunction = library.makeFunction(name: "flowVertex")
        composeDescriptor.fragmentFunction = library.makeFunction(name: "flowCompose")
        composeDescriptor.colorAttachments[0].pixelFormat = .rgba16Float
        let presentDescriptor = MTLRenderPipelineDescriptor()
        presentDescriptor.vertexFunction = library.makeFunction(name: "flowWarpVertex")
        presentDescriptor.fragmentFunction = library.makeFunction(name: "flowWarpFragment")
        presentDescriptor.colorAttachments[0].pixelFormat = colorPixelFormat
        compose = try? device.makeRenderPipelineState(descriptor: composeDescriptor)
        present = try? device.makeRenderPipelineState(descriptor: presentDescriptor)
        queue = device.makeCommandQueue()
        return compose != nil && present != nil && queue != nil
    }

    private var didPrewarm = false

    /// Compiles the pipelines and the blur kernel ahead of the first visible
    /// frame, which otherwise paid for them during the page transition.
    func prewarm() {
        guard !didPrewarm, let device, prepare(), let queue else { return }
        didPrewarm = true
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: 16, height: 16,
                                                                  mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite, .renderTarget]
        descriptor.storageMode = .private
        guard let source = device.makeTexture(descriptor: descriptor),
              let destination = device.makeTexture(descriptor: descriptor),
              let buffer = queue.makeCommandBuffer() else { return }
        MPSImageGaussianBlur(device: device, sigma: LumaFlowRenderer.blurSigma)
            .encode(commandBuffer: buffer, sourceTexture: source, destinationTexture: destination)
        buffer.commit()
    }

    func cachedTexture(for image: PlatformImage) -> MTLTexture? {
        let key = ObjectIdentifier(image)
        guard let entry = textures[key] else { return nil }
        guard entry.image === image else {
            textures[key] = nil
            textureOrder.removeAll { $0 == key }
            return nil
        }
        return entry.texture
    }

    /// Downsamples the artwork off the main thread and uploads it.
    func texture(for image: PlatformImage) async -> MTLTexture? {
        let key = ObjectIdentifier(image)
        if let cached = cachedTexture(for: image) { return cached }
        if let running = inFlight[key] { return await running.value }
        guard let device, let cgImage = Self.cgImage(image) else { return nil }
        let task = Task.detached(priority: .userInitiated) { () -> MTLTexture? in
            Self.makeTexture(cgImage: cgImage, device: device)
        }
        inFlight[key] = task
        let texture = await task.value
        inFlight[key] = nil
        if let texture {
            textures[key] = Entry(image: image, texture: texture)
            textureOrder.removeAll { $0 == key }
            textureOrder.append(key)
            // Current, previous and one prepared-ahead cover.
            while textureOrder.count > 4 { textures[textureOrder.removeFirst()] = nil }
        }
        return texture
    }

    func purge() {
        textures.removeAll()
        textureOrder.removeAll()
    }

    private static func cgImage(_ image: PlatformImage) -> CGImage? {
        return image.cgImage
    }

    /// Draws the artwork into an opaque sRGB bitmap. Transparent regions are
    /// composited over the cover's own average colour instead of black, so
    /// transparent PNGs do not turn the background dark or fringed.
    private nonisolated static func makeTexture(cgImage: CGImage, device: MTLDevice) -> MTLTexture? {
        let side = artworkSide
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .medium
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        context.draw(cgImage, in: rect)
        guard let data = context.data else { return nil }
        let pixels = data.bindMemory(to: UInt8.self, capacity: side * side * 4)
        let hasAlpha = cgImage.alphaInfo != .none && cgImage.alphaInfo != .noneSkipLast
            && cgImage.alphaInfo != .noneSkipFirst
        if hasAlpha {
            // Un-premultiply to find the visible colour, then flatten onto it.
            var sum = SIMD3<Double>(0, 0, 0), weight = 0.0
            for i in 0..<(side * side) {
                let a = Double(pixels[i * 4 + 3]) / 255
                guard a > 0.02 else { continue }
                sum += SIMD3(Double(pixels[i * 4]), Double(pixels[i * 4 + 1]), Double(pixels[i * 4 + 2]))
                weight += a
            }
            let base = weight > 0 ? sum / weight : SIMD3(40, 40, 46)
            for i in 0..<(side * side) {
                let a = Double(pixels[i * 4 + 3]) / 255
                for c in 0..<3 {
                    // Premultiplied colour + (1 − α) · base.
                    let value = Double(pixels[i * 4 + c]) + (1 - a) * base[c]
                    pixels[i * 4 + c] = UInt8(min(255, max(0, value.rounded())))
                }
                pixels[i * 4 + 3] = 255
            }
        }
        var mean = SIMD3<Double>(0, 0, 0)
        for i in 0..<(side * side) {
            mean += SIMD3(Double(pixels[i * 4]), Double(pixels[i * 4 + 1]), Double(pixels[i * 4 + 2]))
        }
        mean /= Double(side * side)
        for i in 0..<(side * side) {
            for c in 0..<3 {
                let value = mean[c] + (Double(pixels[i * 4 + c]) - mean[c]) * artworkContrast
                pixels[i * 4 + c] = UInt8(min(255, max(0, value.rounded())))
            }
        }
        // Not an `_srgb` format on purpose: the whole pipeline works on encoded
        // values and the drawable does not re-encode. Sampling as sRGB decoded
        // to linear and crushed every mid and dark tone toward black.
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: side, height: side, mipmapped: false)
        descriptor.usage = .shaderRead
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0,
                        withBytes: pixels, bytesPerRow: side * 4)
        return texture
    }
}

// MARK: - Per-view renderer

/// Drives one MTKView. Rendering happens at a small offscreen size (the output
/// is a heavy blur) and the drawable is kept at 1× scale, which is what keeps
/// the GPU cost low.
@MainActor
final class LumaFlowRenderer: NSObject, MTKViewDelegate {
    struct Settings: Equatable {
        var renderEnabled = false
        var motionEnabled = false
        var pulseEnabled = false
        var framesPerSecond = 30
    }

    /// The composition extends past the view by this factor (see the shader).
    static let overscan: Float = 1.6
    /// Long side of the offscreen composition in pixels: 160 across the view.
    static let offscreenLongSide = 256
    /// Gaussian sigma in offscreen pixels (≈ 1/9 of the screen's long side):
    /// shapes from the cover dissolve into broad fields of colour.
    static let blurSigma: Float = 18
    /// Two triangles per cell of the 28 × 28 grid (`kCells` in the shader).
    static let warpVertexCount = 6 * 28 * 28
    static let crossfadeSeconds: Double = 0.45

    private static let pendingStart: Double = -1

    private weak var view: MTKView?
    private var settings = Settings()
    private var current: MTLTexture?
    private var previous: MTLTexture?
    private var crossfadeStart: Double?
    private var requestedImage: ObjectIdentifier?
    private var artworkTask: Task<Void, Never>?
    private var composeTarget: MTLTexture?
    private var blurTarget: MTLTexture?
    private var blur: MPSImageGaussianBlur?
    private var smoothedPulse: Float = 0
    private var lastFrame: Double = 0
    private var listening = false
    private let inFlight = DispatchSemaphore(value: 2)
    var onUnavailable: (() -> Void)?

    func attach(_ view: MTKView) {
        self.view = view
        let resources = LumaFlowResources.shared
        guard let device = resources.device, resources.prepare(colorPixelFormat: view.colorPixelFormat) else {
            onUnavailable?()
            return
        }
        view.device = device
        view.delegate = self
        view.framebufferOnly = true
        view.autoResizeDrawable = true
        view.contentScaleFactor = 1 // the image is a blur; 1× is indistinguishable and ~9× cheaper
        view.isOpaque = true
        view.clearColor = MTLClearColorMake(0, 0, 0, 1)
        // The pixels are sRGB values; without this a P3 display over-saturates them.
        (view.layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        blur = MPSImageGaussianBlur(device: device, sigma: Self.blurSigma)
        blur?.edgeMode = .clamp
        applyPacing()
    }

    func detach() {
        artworkTask?.cancel()
        setListening(false)
        LumaFlowClock.shared.setRunning(false, owner: self)
        view?.delegate = nil
        view = nil
    }

    func update(image: PlatformImage?, settings: Settings) {
        let changed = settings != self.settings
        self.settings = settings
        LumaFlowClock.shared.setRunning(settings.renderEnabled && settings.motionEnabled, owner: self)
        setListening(settings.renderEnabled && settings.pulseEnabled)
        if !settings.pulseEnabled { smoothedPulse = 0 }
        if let image { install(image) }
        if changed { applyPacing() }
    }

    private func install(_ image: PlatformImage) {
        let id = ObjectIdentifier(image)
        guard id != requestedImage else { return }
        requestedImage = id
        if let ready = LumaFlowResources.shared.cachedTexture(for: image) {
            swap(to: ready)
            return
        }
        artworkTask?.cancel()
        artworkTask = Task { [weak self] in
            let texture = await LumaFlowResources.shared.texture(for: image)
            guard !Task.isCancelled, let self, self.requestedImage == id, let texture else { return }
            self.swap(to: texture)
        }
    }

    private func swap(to texture: MTLTexture) {
        guard texture !== current else { return }
        if current != nil {
            previous = current
            // Timed from the first frame drawn, so work on the main thread during
            // a track change cannot swallow the start of the fade.
            crossfadeStart = Self.pendingStart
        }
        current = texture
        // The display link (or the pending redisplay when paused) draws the next
        // frame. Drawing here as well could wait for a drawable on the main thread
        // in the middle of a track or page change.
        applyPacing()
        view?.setNeedsDisplay()
    }

    /// Continuous drawing only while something moves; otherwise the view draws
    /// on demand (artwork change, resize, setting change).
    private func applyPacing() {
        guard let view else { return }
        let animating = settings.renderEnabled
            && (settings.motionEnabled || settings.pulseEnabled || crossfadeStart != nil)
        view.preferredFramesPerSecond = crossfadeStart == nil ? settings.framesPerSecond
            : LumaFlowPolicy.crossfadeFramesPerSecond(base: settings.framesPerSecond)
        view.enableSetNeedsDisplay = !animating
        view.isPaused = !animating
        if !animating && settings.renderEnabled { view.setNeedsDisplay() }
    }

    private func setListening(_ active: Bool) {
        guard active != listening else { return }
        listening = active
        if active { PlaybackBeatMeter.shared.retainUIListening(bass: true) }
        else { PlaybackBeatMeter.shared.releaseUIListening(bass: true) }
    }

    nonisolated func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        MainActor.assumeIsolated {
            composeTarget = nil
            blurTarget = nil
            view.setNeedsDisplay()
        }
    }

    nonisolated func draw(in view: MTKView) {
        MainActor.assumeIsolated { render(in: view) }
    }

    private func ensureTargets(drawableSize: CGSize, device: MTLDevice) -> Bool {
        let aspect = max(0.2, min(5, drawableSize.width / max(1, drawableSize.height)))
        let long = Double(Self.offscreenLongSide)
        let width = Int(aspect >= 1 ? long : max(16, long * aspect))
        let height = Int(aspect >= 1 ? max(16, long / aspect) : long)
        if let composeTarget, composeTarget.width == width, composeTarget.height == height, blurTarget != nil {
            return true
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead, .shaderWrite]
        descriptor.storageMode = .private
        composeTarget = device.makeTexture(descriptor: descriptor)
        blurTarget = device.makeTexture(descriptor: descriptor)
        return composeTarget != nil && blurTarget != nil
    }

    private func render(in view: MTKView) {
        let resources = LumaFlowResources.shared
        guard settings.renderEnabled, let current, let device = resources.device,
              let compose = resources.compose, let present = resources.present,
              let queue = resources.queue, let blur,
              view.drawableSize.width > 0, view.drawableSize.height > 0,
              ensureTargets(drawableSize: view.drawableSize, device: device),
              let composeTarget, let blurTarget
        else { return }
        guard inFlight.wait(timeout: .now()) == .success else { return }
        guard let descriptor = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let commandBuffer = queue.makeCommandBuffer() else {
            inFlight.signal()
            return
        }

        let now = CACurrentMediaTime()
        let dt = lastFrame > 0 ? Float(min(0.1, max(0, now - lastFrame))) : 0
        lastFrame = now
        // The analyzer already smooths; this only bridges display-rate sampling.
        let target = settings.pulseEnabled ? BassPulseAnalyzer.shared.pulsePower : 0
        let tau: Float = target > smoothedPulse ? 0.02 : 0.12
        smoothedPulse += (target - smoothedPulse) * (dt > 0 ? 1 - exp(-dt / tau) : 1)

        var crossfade: Float = 1
        if var start = crossfadeStart {
            if start == Self.pendingStart { start = now; crossfadeStart = now }
            let x = min(1, (now - start) / Self.crossfadeSeconds)
            crossfade = Float(x * x * (3 - 2 * x))
            if x >= 1 { crossfadeStart = nil; previous = nil; applyPacing() }
        }

        var uniforms = FlowUniforms(
            time: Float(LumaFlowClock.shared.time(now: now).truncatingRemainder(dividingBy: 86_400)),
            aspect: Float(view.drawableSize.width / view.drawableSize.height),
            pulse: smoothedPulse,
            crossfade: crossfade,
            // One grade for light and dark mode: the player always uses white
            // text. Values fitted to the Music player (docs/BACKGROUND_ENGINE.md).
            scrim: 0.37,
            satBoost: 1.6,
            satCut: 1.0,
            warp: 1,
            overscan: Self.overscan)

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = composeTarget
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) {
            encoder.setRenderPipelineState(compose)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<FlowUniforms>.stride, index: 0)
            encoder.setFragmentTexture(current, index: 0)
            encoder.setFragmentTexture(previous ?? current, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
        blur.encode(commandBuffer: commandBuffer, sourceTexture: composeTarget, destinationTexture: blurTarget)

        descriptor.colorAttachments[0].loadAction = .dontCare
        if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) {
            encoder.setRenderPipelineState(present)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<FlowUniforms>.stride, index: 0)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<FlowUniforms>.stride, index: 0)
            encoder.setFragmentTexture(blurTarget, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: Self.warpVertexCount)
            encoder.endEncoding()
        }
        let gate = inFlight
        commandBuffer.addCompletedHandler { _ in gate.signal() }
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}
