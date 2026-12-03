#if os(macOS)
import AppKit
import CoreText
import Metal
import QuartzCore
import SwiftUI
import simd

struct HomeCarouselAlbum: Identifiable, Hashable {
    let id: Int
    let name: String
    let artistName: String
    let coverURL: URL?
}

// MARK: - 120 Hz Dual-State Spring Physics Engine (P1 Open Showcase <-> P2 Folded Spine Shelf)

@MainActor
final class AlbumCarouselPhysics: ObservableObject {
    @Published private(set) var settledIndex: Int = 0
    @Published private(set) var isSettled: Bool = true

    private(set) var progress: Double = 0
    private(set) var velocity: Double = 0 // cards per second
    private(set) var foldFactor: Double = 0 // 0 = P1 open showcase, 1 = P2 edge-on shelf
    private(set) var foldVelocity: Double = 0
    private(set) var itemCount: Int = 0

    /// Called at most once per 120 Hz VSync tick (or on discrete state sync when idle).
    var onFrame: (() -> Void)?

    private var targetIndex: Int = 0
    private var isDragging = false
    private var rawDragProgress: Double = 0
    private var dragStartProgress: Double = 0
    private var dragPeakDisplacement: Double = 0
    private var samples: [(time: TimeInterval, progress: Double)] = []
    private var clickSlideHoldFoldUntil: CFTimeInterval = 0

    private var displayLink: CADisplayLink?
    private var lastFrameTime: CFTimeInterval?
    private var linkTarget: LinkTarget?
    private weak var hostView: NSView?

    // Position spring: gentle inertial deceleration with soft magnetic center snap (zeta ≈ 0.94)
    private static let posStiffness: Double = 128.0
    private static let posDamping: Double = 21.2
    // Fold spring: crisp tactile swing between P1 open showcase and P2 edge-on shelf (zeta ≈ 0.92)
    private static let foldStiffness: Double = 140.0
    private static let foldDamping: Double = 21.8

    var isAnimating: Bool { displayLink != nil }

    func attach(to view: NSView?) {
        guard hostView !== view else { return }
        stopDisplayLink()
        hostView = view
        if view != nil && needsTick {
            startDisplayLink()
        }
        onFrame?()
    }

    func syncItemCount(_ count: Int) {
        guard count != itemCount else { return }
        let wasEmpty = itemCount == 0
        itemCount = count
        guard count > 0 else {
            stopDisplayLink()
            progress = 0
            rawDragProgress = 0
            settledIndex = 0
            targetIndex = 0
            velocity = 0
            foldFactor = 0
            foldVelocity = 0
            isSettled = true
            onFrame?()
            return
        }
        if wasEmpty {
            let initial = count >= 5 ? 2 : (count >= 3 ? 1 : 0)
            progress = Double(initial)
            rawDragProgress = Double(initial)
            targetIndex = initial
            settledIndex = initial
            velocity = 0
            foldFactor = 0
            foldVelocity = 0
            isSettled = true
        } else {
            let maxIdx = count - 1
            targetIndex = min(targetIndex, maxIdx)
            settledIndex = min(settledIndex, maxIdx)
            if progress > Double(maxIdx) {
                progress = Double(maxIdx)
                rawDragProgress = Double(maxIdx)
                velocity = 0
            }
        }
        onFrame?()
    }

    // MARK: - Pointer / Trackpad drag lifecycle

    func catchMidFlight() {
        guard itemCount > 0 else { return }
        clickSlideHoldFoldUntil = 0
        velocity = 0
        rawDragProgress = progress
        if !isSettled || displayLink != nil {
            isSettled = false
            startDisplayLink()
        }
    }

    func beginDrag(timestamp: TimeInterval) {
        guard itemCount > 0 else { return }
        clickSlideHoldFoldUntil = 0
        isDragging = true
        isSettled = false
        dragStartProgress = progress
        rawDragProgress = progress
        dragPeakDisplacement = 0
        velocity = 0
        samples.removeAll(keepingCapacity: true)
        samples.append((timestamp, progress))
        startDisplayLink()
    }

    func updateDrag(translationX: CGFloat, step: CGFloat, timestamp: TimeInterval) {
        guard isDragging, itemCount > 0, step > 1 else { return }
        let raw = dragStartProgress - Double(translationX / step)
        let clamped = Self.rubberBanded(raw, maxIndex: Double(itemCount - 1))
        rawDragProgress = clamped
        dragPeakDisplacement = max(dragPeakDisplacement, abs(clamped - dragStartProgress))
        recordSample(time: timestamp, progress: clamped)
        if displayLink == nil {
            progress = clamped
            onFrame?()
        }
    }

    func endDrag(timestamp: TimeInterval) {
        guard isDragging else { return }
        isDragging = false
        guard itemCount > 0 else { return }

        let v = estimatedVelocity(at: timestamp)
        velocity = max(-15.0, min(15.0, v))
        let target = chooseTarget(releaseVelocity: velocity)
        launchSpring(to: target)
    }

    func select(index: Int) {
        guard itemCount > 0 else { return }
        let clamped = min(max(index, 0), itemCount - 1)
        isDragging = false
        let dist = abs(Double(clamped) - progress)
        if dist > 0.35 {
            clickSlideHoldFoldUntil = CACurrentMediaTime() + min(0.22, 0.10 + dist * 0.05)
        }
        launchSpring(to: clamped)
    }

    // MARK: - Target resolution (slow drag, fast flick, mid-drag reversal)

    private func chooseTarget(releaseVelocity v: Double) -> Int {
        let maxIdx = itemCount - 1
        guard maxIdx > 0 else { return 0 }
        if progress <= 0 { return 0 }
        if progress >= Double(maxIdx) { return maxIdx }

        let origin = Int(dragStartProgress.rounded())
        let delta = progress - dragStartProgress
        let flickThreshold = 0.85

        if abs(v) >= flickThreshold {
            let projected = progress + v * 0.22
            var candidate: Int
            if v > 0 {
                candidate = max(Int(ceil(progress)), Int(projected.rounded()))
            } else {
                candidate = min(Int(floor(progress)), Int(projected.rounded()))
            }
            let maxJump = 4
            candidate = min(max(candidate, origin - maxJump), origin + maxJump)
            return min(max(candidate, 0), maxIdx)
        }

        if abs(delta) < 0.28 && abs(progress - Double(origin)) < 0.35 {
            return min(max(origin, 0), maxIdx)
        }

        let biased = progress + v * 0.14
        return min(max(Int(biased.rounded()), 0), maxIdx)
    }

    private func launchSpring(to index: Int) {
        targetIndex = min(max(index, 0), max(0, itemCount - 1))
        isSettled = false
        startDisplayLink()
    }

    private func desiredFoldTarget(now: CFTimeInterval) -> Double {
        if isDragging {
            let liveSpeed = abs(estimatedVelocity(at: now))
            let displacement = max(abs(progress - dragStartProgress), dragPeakDisplacement * 0.65)
            let raw = displacement * 2.8 + liveSpeed * 0.42
            return min(1.0, max(0.18, raw))
        }
        if now < clickSlideHoldFoldUntil {
            return 0.92
        }
        let dist = abs(progress - Double(targetIndex))
        let speed = abs(velocity)
        if dist > 0.38 || speed > 1.35 {
            return 1.0
        }
        if dist > 0.14 || speed > 0.55 {
            let t = max((dist - 0.14) / 0.24, (speed - 0.55) / 0.80)
            return min(1.0, max(0.0, t))
        }
        return 0.0
    }

    private var needsTick: Bool {
        if isDragging { return true }
        let dist = abs(progress - Double(targetIndex))
        let foldDist = abs(foldFactor - desiredFoldTarget(now: CACurrentMediaTime()))
        return dist > 0.0006 || abs(velocity) > 0.005 || foldDist > 0.0008 || abs(foldVelocity) > 0.005
    }

    private func recordSample(time: TimeInterval, progress: Double) {
        if let last = samples.last, time <= last.time {
            samples[samples.count - 1] = (time, progress)
        } else {
            samples.append((time, progress))
        }
        let cutoff = time - 0.085
        var dropCount = 0
        while samples.count - dropCount > 2, samples[dropCount].time < cutoff {
            dropCount += 1
        }
        if dropCount > 0 {
            samples.removeFirst(dropCount)
        }
    }

    private func estimatedVelocity(at endTime: TimeInterval) -> Double {
        guard let last = samples.last else { return 0 }
        if endTime - last.time > 0.065 { return 0 }
        let cutoff = last.time - 0.070
        var firstIdx = samples.count - 1
        while firstIdx > 0 && samples[firstIdx - 1].time >= cutoff {
            firstIdx -= 1
        }
        guard firstIdx < samples.count - 1 else { return 0 }
        let first = samples[firstIdx]
        let dt = last.time - first.time
        guard dt > 0.004 else { return 0 }
        return (last.progress - first.progress) / dt
    }

    private static func rubberBanded(_ value: Double, maxIndex: Double) -> Double {
        let limit = 0.42
        if value < 0 {
            let over = -value
            return -(limit * (1 - 1 / (over / limit * 0.6 + 1)))
        }
        if value > maxIndex {
            let over = value - maxIndex
            return maxIndex + limit * (1 - 1 / (over / limit * 0.6 + 1))
        }
        return value
    }

    // MARK: - 120 Hz ProMotion CADisplayLink

    private final class LinkTarget: NSObject {
        weak var owner: AlbumCarouselPhysics?
        @objc func step(_ link: CADisplayLink) {
            MainActor.assumeIsolated { owner?.tick(link) }
        }
    }

    private func startDisplayLink() {
        guard displayLink == nil, let hostView else { return }
        let target = LinkTarget()
        target.owner = self
        self.linkTarget = target
        let link = hostView.displayLink(target: target, selector: #selector(LinkTarget.step(_:)))
        let maxFPS = Float(hostView.window?.screen?.maximumFramesPerSecond ?? NSScreen.main?.maximumFramesPerSecond ?? 120)
        let preferred = max(60, min(120, maxFPS))
        let minimum = preferred >= 120 ? Float(80) : Float(60)
        link.preferredFrameRateRange = CAFrameRateRange(minimum: minimum, maximum: preferred, preferred: preferred)
        link.add(to: .main, forMode: .common)
        displayLink = link
        lastFrameTime = nil
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        lastFrameTime = nil
        linkTarget = nil
    }

    private func tick(_ link: CADisplayLink) {
        let frameTime = link.targetTimestamp > 0 ? link.targetTimestamp : CACurrentMediaTime()
        guard let last = lastFrameTime else {
            lastFrameTime = frameTime
            if isDragging { progress = rawDragProgress }
            onFrame?()
            return
        }
        let dt = min(max(frameTime - last, 1.0 / 240.0), 1.0 / 30.0)
        lastFrameTime = frameTime

        let now = CACurrentMediaTime()
        let foldTarget = desiredFoldTarget(now: now)
        let target = Double(targetIndex)

        if isDragging {
            let alpha = 1.0 - exp(-dt * 120.0)
            let prev = progress
            progress += (rawDragProgress - progress) * alpha
            if dt > 0.001 {
                velocity = (progress - prev) / dt
            }
        }

        let subSteps = max(1, Int(ceil(dt * 240.0)))
        let h = dt / Double(subSteps)

        var x = progress
        var v = velocity
        var f = foldFactor
        var fv = foldVelocity

        for _ in 0..<subSteps {
            if !isDragging {
                let a = -Self.posStiffness * (x - target) - Self.posDamping * v
                v += a * h
                x += v * h
            }
            let fa = -Self.foldStiffness * (f - foldTarget) - Self.foldDamping * fv
            fv += fa * h
            f = min(1.0, max(0.0, f + fv * h))
        }

        if !isDragging {
            progress = x
            velocity = v
        }
        foldFactor = f
        foldVelocity = fv
        onFrame?()

        if !isDragging && !isSettled
            && abs(x - target) < 0.022 && abs(v) < 0.16 && f < 0.16 {
            commitSettled(targetIndex)
        }

        if !isDragging && !needsTick {
            progress = target
            velocity = 0
            foldFactor = 0
            foldVelocity = 0
            stopDisplayLink()
            commitSettled(targetIndex)
            onFrame?()
        }
    }

    private func commitSettled(_ index: Int) {
        if settledIndex != index { settledIndex = index }
        if !isSettled { isSettled = true }
    }

    deinit {
        displayLink?.invalidate()
    }
}

// MARK: - Pure Raw Metal 3D CD-Shelf Renderer (Zero SceneKit, Dedicated Worker Queue, 120 Hz)

private struct CarouselVertex {
    var position: SIMD3<Float>
    var normal: SIMD3<Float>
    var uv: SIMD2<Float>
    var faceKind: UInt32 // 0 = cover (+Z/-Z), 1 = spine (-X/+X), 2 = edge (+Y/-Y)
    var _pad: UInt32 = 0
}

private struct BoxDrawUniforms {
    var mvp: simd_float4x4
    var model: simd_float4x4
    var edgeColor: SIMD4<Float>
    var cameraPosAndOpacity: SIMD4<Float>
}

private struct ShadowDrawUniforms {
    var mvp: simd_float4x4
    var alpha: Float
    var _pad0: Float = 0
    var _pad1: Float = 0
    var _pad2: Float = 0
}

private final class CarouselAlbumTextures: NSObject, @unchecked Sendable {
    let cover: MTLTexture
    let spine: MTLTexture
    let edgeColor: SIMD4<Float> // linear-ish sRGB color passed to edge face

    init(cover: MTLTexture, spine: MTLTexture, edgeColor: SIMD4<Float>) {
        self.cover = cover
        self.spine = spine
        self.edgeColor = edgeColor
    }
}

private struct AlbumDrawInstance: @unchecked Sendable {
    var model: simd_float4x4
    var posX: Float
    var opacity: Float
    var haloAlpha: Float
    var contactAlpha: Float
    var cover: MTLTexture
    var spine: MTLTexture
    var edgeColor: SIMD4<Float>
}

private struct CarouselRenderSnapshot: @unchecked Sendable {
    var surface: CAMetalLayer
    var drawableSize: CGSize
    var viewProjection: simd_float4x4
    var cameraPos: SIMD3<Float>
    var items: [AlbumDrawInstance]
}

/// Shared pure-Metal 3D pipeline with dedicated render worker queue & triple buffering:
/// - Main thread never blocks on `CAMetalLayer.nextDrawable()`.
/// - Total scene geometry is ~192 triangles (~0.15ms GPU on Apple Silicon).
/// - Exact sRGB color pipeline (`.bgra8Unorm_srgb` + `.rgba8Unorm_srgb` mipmapped textures).
private final class CarouselMetalEngine: @unchecked Sendable {
    static let shared = CarouselMetalEngine()

    let device: MTLDevice?
    let queue: MTLCommandQueue?
    let sampleCount: Int

    private let boxOpaquePipeline: MTLRenderPipelineState?
    private let boxBlendPipeline: MTLRenderPipelineState?
    private let shadowPipeline: MTLRenderPipelineState?
    private let depthWriteState: MTLDepthStencilState?
    private let depthReadOnlyState: MTLDepthStencilState?
    private let sampler: MTLSamplerState?

    private let boxVertexBuffer: MTLBuffer?
    private let boxIndexBuffer: MTLBuffer?
    private let boxIndexCount: Int
    private let haloVertexBuffer: MTLBuffer?
    private let contactVertexBuffer: MTLBuffer?

    let lightPlaceholderCover: MTLTexture?
    let darkPlaceholderCover: MTLTexture?
    let lightPlaceholderSpine: MTLTexture?
    let darkPlaceholderSpine: MTLTexture?
    private let haloShadowTexture: MTLTexture?
    private let contactShadowTexture: MTLTexture?

    private let textureCache: NSCache<NSString, CarouselAlbumTextures> = {
        let cache = NSCache<NSString, CarouselAlbumTextures>()
        cache.countLimit = 48
        return cache
    }()

    // Dedicated Metal encoding thread + non-blocking frame-drop gate + 3 in-flight GPU slots
    private let renderQueue = DispatchQueue(
        label: "wow.caicai.coda.carousel-metal",
        qos: .userInteractive,
        autoreleaseFrequency: .workItem
    )
    private let frameGate = DispatchSemaphore(value: 1)
    private let inFlightSlots = DispatchSemaphore(value: 3)

    // Worker-thread-only MSAA / depth render targets (reallocated only on viewport resize)
    private var msaaColorTex: MTLTexture?
    private var msaaDepthTex: MTLTexture?
    private var allocatedWidth: Int = 0
    private var allocatedHeight: Int = 0

    private static let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let rgbaInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

    private init() {
        let device = MTLCreateSystemDefaultDevice()
        self.device = device
        self.queue = device?.makeCommandQueue()
        let msaa = (device?.supportsTextureSampleCount(2) == true) ? 2 : 1
        self.sampleCount = msaa

        guard let device, let queue else {
            boxOpaquePipeline = nil
            boxBlendPipeline = nil
            shadowPipeline = nil
            depthWriteState = nil
            depthReadOnlyState = nil
            sampler = nil
            boxVertexBuffer = nil
            boxIndexBuffer = nil
            boxIndexCount = 0
            haloVertexBuffer = nil
            contactVertexBuffer = nil
            lightPlaceholderCover = nil
            darkPlaceholderCover = nil
            lightPlaceholderSpine = nil
            darkPlaceholderSpine = nil
            haloShadowTexture = nil
            contactShadowTexture = nil
            return
        }

        // Compile inline MSL shaders once
        var opaquePSO: MTLRenderPipelineState?
        var blendPSO: MTLRenderPipelineState?
        var shadowPSO: MTLRenderPipelineState?
        if let lib = try? device.makeLibrary(source: Self.mslSource, options: nil) {
            let boxDesc = MTLRenderPipelineDescriptor()
            boxDesc.vertexFunction = lib.makeFunction(name: "boxVertex")
            boxDesc.fragmentFunction = lib.makeFunction(name: "boxFragment")
            boxDesc.rasterSampleCount = msaa
            boxDesc.colorAttachments[0].pixelFormat = .bgra8Unorm_srgb
            boxDesc.depthAttachmentPixelFormat = .depth32Float
            opaquePSO = try? device.makeRenderPipelineState(descriptor: boxDesc)

            // Premultiplied alpha blending for edge-fading albums
            boxDesc.colorAttachments[0].isBlendingEnabled = true
            boxDesc.colorAttachments[0].rgbBlendOperation = .add
            boxDesc.colorAttachments[0].alphaBlendOperation = .add
            boxDesc.colorAttachments[0].sourceRGBBlendFactor = .one
            boxDesc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
            boxDesc.colorAttachments[0].sourceAlphaBlendFactor = .one
            boxDesc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            blendPSO = try? device.makeRenderPipelineState(descriptor: boxDesc)

            let shadowDesc = MTLRenderPipelineDescriptor()
            shadowDesc.vertexFunction = lib.makeFunction(name: "shadowVertex")
            shadowDesc.fragmentFunction = lib.makeFunction(name: "shadowFragment")
            shadowDesc.rasterSampleCount = msaa
            shadowDesc.colorAttachments[0].pixelFormat = .bgra8Unorm_srgb
            shadowDesc.depthAttachmentPixelFormat = .depth32Float
            shadowDesc.colorAttachments[0].isBlendingEnabled = true
            shadowDesc.colorAttachments[0].rgbBlendOperation = .add
            shadowDesc.colorAttachments[0].alphaBlendOperation = .add
            shadowDesc.colorAttachments[0].sourceRGBBlendFactor = .one
            shadowDesc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
            shadowDesc.colorAttachments[0].sourceAlphaBlendFactor = .one
            shadowDesc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            shadowPSO = try? device.makeRenderPipelineState(descriptor: shadowDesc)
        }
        boxOpaquePipeline = opaquePSO
        boxBlendPipeline = blendPSO
        shadowPipeline = shadowPSO

        let dsWrite = MTLDepthStencilDescriptor()
        dsWrite.depthCompareFunction = .lessEqual
        dsWrite.isDepthWriteEnabled = true
        depthWriteState = device.makeDepthStencilState(descriptor: dsWrite)

        let dsRead = MTLDepthStencilDescriptor()
        dsRead.depthCompareFunction = .lessEqual
        dsRead.isDepthWriteEnabled = false
        depthReadOnlyState = device.makeDepthStencilState(descriptor: dsRead)

        let sampDesc = MTLSamplerDescriptor()
        sampDesc.minFilter = .linear
        sampDesc.magFilter = .linear
        sampDesc.mipFilter = .linear
        sampDesc.maxAnisotropy = 4
        sampDesc.sAddressMode = .clampToEdge
        sampDesc.tAddressMode = .clampToEdge
        sampler = device.makeSamplerState(descriptor: sampDesc)

        // Build static 3D physical CD digipak mesh (1.0 × 1.0 × 0.088)
        let (verts, indices) = Self.buildBoxGeometry(halfW: 0.5, halfH: 0.5, halfD: 0.044)
        boxVertexBuffer = device.makeBuffer(
            bytes: verts,
            length: verts.count * MemoryLayout<CarouselVertex>.stride,
            options: .storageModeShared
        )
        boxIndexBuffer = device.makeBuffer(
            bytes: indices,
            length: indices.count * MemoryLayout<UInt16>.stride,
            options: .storageModeShared
        )
        boxIndexCount = indices.count

        // Perimeter halo shadow quad (1.24 × 1.24 at y = -0.015, z = 0)
        let haloVerts = Self.buildHaloQuad(halfW: 0.62, halfH: 0.62, yOffset: -0.015)
        haloVertexBuffer = device.makeBuffer(
            bytes: haloVerts,
            length: haloVerts.count * MemoryLayout<CarouselVertex>.stride,
            options: .storageModeShared
        )

        // Ground contact shadow quad (1.24 × 0.42 horizontal at y = -0.515)
        let contactVerts = Self.buildContactQuad(halfW: 0.62, halfD: 0.21, y: -0.515)
        contactVertexBuffer = device.makeBuffer(
            bytes: contactVerts,
            length: contactVerts.count * MemoryLayout<CarouselVertex>.stride,
            options: .storageModeShared
        )

        // Built-in placeholder & baked soft shadow textures
        lightPlaceholderCover = Self.makeSolidTexture(device: device, r: 224, g: 224, b: 226)
        darkPlaceholderCover = Self.makeSolidTexture(device: device, r: 46, g: 46, b: 50)
        lightPlaceholderSpine = Self.makeSolidTexture(device: device, r: 214, g: 214, b: 218)
        darkPlaceholderSpine = Self.makeSolidTexture(device: device, r: 52, g: 52, b: 56)
        haloShadowTexture = Self.makePerimeterShadowTexture(device: device, queue: queue)
        contactShadowTexture = Self.makeContactShadowTexture(device: device, queue: queue)
    }

    var isReady: Bool {
        boxOpaquePipeline != nil && boxBlendPipeline != nil && shadowPipeline != nil
            && boxVertexBuffer != nil && boxIndexBuffer != nil
    }

    func cachedTextures(for album: HomeCarouselAlbum) -> CarouselAlbumTextures? {
        textureCache.object(forKey: "\(album.id):\(album.name)" as NSString)
    }

    /// Background-safe texture preparation: resizes cover to ≤640×640, extracts edge color,
    /// renders vertical CoreText CD spine, and uploads mipmapped sRGB `MTLTexture`s off MainActor.
    func prepareTextures(
        albumID: Int,
        title: String,
        artist: String,
        sourceCG: CGImage
    ) -> CarouselAlbumTextures? {
        let key = "\(albumID):\(title)" as NSString
        if let cached = textureCache.object(forKey: key) {
            return cached
        }
        guard let device, let queue else { return nil }

        let side = min(640, max(128, max(sourceCG.width, sourceCG.height)))
        guard let coverPixels = Self.rasterizeCoverRGBA(sourceCG, side: side),
              let coverTex = Self.uploadSRGBTexture(
                device: device, queue: queue,
                width: side, height: side, pixels: coverPixels, mipmapped: true
              ) else {
            return nil
        }

        let (r, g, b) = Self.sampleDominantEdgeRGB(pixels: coverPixels, side: side)
        let spineW = 76
        let spineH = 640
        guard let spinePixels = Self.renderSpineRGBA(
            title: title, artist: artist,
            width: spineW, height: spineH,
            red: r, green: g, blue: b
        ),
        let spineTex = Self.uploadSRGBTexture(
            device: device, queue: queue,
            width: spineW, height: spineH, pixels: spinePixels, mipmapped: true
        ) else {
            return nil
        }

        // Convert sRGB edge color to linear for the linear shader pipeline
        let linR = powf(Float(r), 2.2)
        let linG = powf(Float(g), 2.2)
        let linB = powf(Float(b), 2.2)
        let result = CarouselAlbumTextures(
            cover: coverTex,
            spine: spineTex,
            edgeColor: SIMD4<Float>(linR, linG, linB, 1.0)
        )
        textureCache.setObject(result, forKey: key)
        return result
    }

    /// Non-blocking submission onto the dedicated high-priority Metal render queue.
    /// If the worker is still encoding the previous frame, drops this frame gracefully
    /// instead of stalling the main thread.
    func submit(_ snapshot: CarouselRenderSnapshot, force: Bool = false) {
        guard isReady, snapshot.drawableSize.width >= 2, snapshot.drawableSize.height >= 2 else { return }
        if !force {
            guard frameGate.wait(timeout: .now()) == .success else { return }
        } else {
            _ = frameGate.wait(timeout: .now() + .milliseconds(16))
        }
        renderQueue.async { [self] in
            defer { frameGate.signal() }
            encodeAndPresent(snapshot)
        }
    }

    private func encodeAndPresent(_ snapshot: CarouselRenderSnapshot) {
        guard let device, let queue,
              let boxOpaquePipeline, let boxBlendPipeline, let shadowPipeline,
              let depthWriteState, let depthReadOnlyState, let sampler,
              let boxVertexBuffer, let boxIndexBuffer,
              let haloVertexBuffer, let contactVertexBuffer else { return }

        guard inFlightSlots.wait(timeout: .now() + .milliseconds(16)) == .success else { return }

        let width = Int(snapshot.drawableSize.width)
        let height = Int(snapshot.drawableSize.height)
        guard width >= 2, height >= 2 else {
            inFlightSlots.signal()
            return
        }

        ensureAttachments(device: device, width: width, height: height)
        guard let msaaDepthTex,
              let drawable = snapshot.surface.nextDrawable(),
              let commandBuffer = queue.makeCommandBuffer() else {
            inFlightSlots.signal()
            return
        }

        let pass = MTLRenderPassDescriptor()
        if sampleCount > 1, let msaaColorTex {
            pass.colorAttachments[0].texture = msaaColorTex
            pass.colorAttachments[0].resolveTexture = drawable.texture
            pass.colorAttachments[0].storeAction = .multisampleResolve
        } else {
            pass.colorAttachments[0].texture = drawable.texture
            pass.colorAttachments[0].storeAction = .store
        }
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)

        pass.depthAttachment.texture = msaaDepthTex
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth = 1.0

        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            inFlightSlots.signal()
            return
        }

        encoder.setViewport(MTLViewport(
            originX: 0, originY: 0,
            width: Double(width), height: Double(height),
            znear: 0, zfar: 1
        ))
        encoder.setFrontFacing(.counterClockwise)

        let vp = snapshot.viewProjection

        // 1. Opaque album boxes (front-to-back order for early-Z rejection!)
        encoder.setRenderPipelineState(boxOpaquePipeline)
        encoder.setDepthStencilState(depthWriteState)
        encoder.setCullMode(.back)
        encoder.setVertexBuffer(boxVertexBuffer, offset: 0, index: 0)
        encoder.setFragmentSamplerState(sampler, index: 0)

        var fadingIndices: [Int] = []
        fadingIndices.reserveCapacity(4)

        for idx in snapshot.items.indices {
            let item = snapshot.items[idx]
            if item.opacity < 0.995 {
                fadingIndices.append(idx)
                continue
            }
            var u = BoxDrawUniforms(
                mvp: vp * item.model,
                model: item.model,
                edgeColor: item.edgeColor,
                cameraPosAndOpacity: SIMD4<Float>(snapshot.cameraPos.x, snapshot.cameraPos.y, snapshot.cameraPos.z, 1.0)
            )
            encoder.setVertexBytes(&u, length: MemoryLayout<BoxDrawUniforms>.stride, index: 1)
            encoder.setFragmentBytes(&u, length: MemoryLayout<BoxDrawUniforms>.stride, index: 1)
            encoder.setFragmentTexture(item.cover, index: 0)
            encoder.setFragmentTexture(item.spine, index: 1)
            encoder.drawIndexedPrimitives(
                type: .triangle,
                indexCount: boxIndexCount,
                indexType: .uint16,
                indexBuffer: boxIndexBuffer,
                indexBufferOffset: 0
            )
        }

        // 2. Depth-tested subtle perimeter halo & ground contact shadows (renders AFTER opaque boxes!)
        if let haloShadowTexture, let contactShadowTexture {
            encoder.setRenderPipelineState(shadowPipeline)
            encoder.setDepthStencilState(depthReadOnlyState)
            encoder.setCullMode(.none)
            encoder.setFragmentSamplerState(sampler, index: 0)

            // Halo shadows
            encoder.setVertexBuffer(haloVertexBuffer, offset: 0, index: 0)
            encoder.setFragmentTexture(haloShadowTexture, index: 0)
            for item in snapshot.items {
                let a = item.haloAlpha * item.opacity
                guard a > 0.005 else { continue }
                var su = ShadowDrawUniforms(mvp: vp * item.model, alpha: a)
                encoder.setVertexBytes(&su, length: MemoryLayout<ShadowDrawUniforms>.stride, index: 1)
                encoder.setFragmentBytes(&su, length: MemoryLayout<ShadowDrawUniforms>.stride, index: 1)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
            }

            // Ground contact shadows
            encoder.setVertexBuffer(contactVertexBuffer, offset: 0, index: 0)
            encoder.setFragmentTexture(contactShadowTexture, index: 0)
            for item in snapshot.items {
                let a = item.contactAlpha * item.opacity
                guard a > 0.005 else { continue }
                var su = ShadowDrawUniforms(mvp: vp * item.model, alpha: a)
                encoder.setVertexBytes(&su, length: MemoryLayout<ShadowDrawUniforms>.stride, index: 1)
                encoder.setFragmentBytes(&su, length: MemoryLayout<ShadowDrawUniforms>.stride, index: 1)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
            }
        }

        // 3. Far-edge fading albums (back-to-front by |posX| descending, premultiplied alpha)
        if !fadingIndices.isEmpty {
            fadingIndices.sort { abs(snapshot.items[$0].posX) > abs(snapshot.items[$1].posX) }
            encoder.setRenderPipelineState(boxBlendPipeline)
            encoder.setDepthStencilState(depthWriteState)
            encoder.setCullMode(.back)
            encoder.setVertexBuffer(boxVertexBuffer, offset: 0, index: 0)
            encoder.setFragmentSamplerState(sampler, index: 0)

            for idx in fadingIndices {
                let item = snapshot.items[idx]
                var u = BoxDrawUniforms(
                    mvp: vp * item.model,
                    model: item.model,
                    edgeColor: item.edgeColor,
                    cameraPosAndOpacity: SIMD4<Float>(snapshot.cameraPos.x, snapshot.cameraPos.y, snapshot.cameraPos.z, item.opacity)
                )
                encoder.setVertexBytes(&u, length: MemoryLayout<BoxDrawUniforms>.stride, index: 1)
                encoder.setFragmentBytes(&u, length: MemoryLayout<BoxDrawUniforms>.stride, index: 1)
                encoder.setFragmentTexture(item.cover, index: 0)
                encoder.setFragmentTexture(item.spine, index: 1)
                encoder.drawIndexedPrimitives(
                    type: .triangle,
                    indexCount: boxIndexCount,
                    indexType: .uint16,
                    indexBuffer: boxIndexBuffer,
                    indexBufferOffset: 0
                )
            }
        }

        encoder.endEncoding()
        commandBuffer.present(drawable)
        let slots = inFlightSlots
        commandBuffer.addCompletedHandler { _ in slots.signal() }
        commandBuffer.commit()
    }

    private func ensureAttachments(device: MTLDevice, width: Int, height: Int) {
        guard width != allocatedWidth || height != allocatedHeight || msaaDepthTex == nil else { return }
        allocatedWidth = width
        allocatedHeight = height

        if sampleCount > 1 {
            let colorDesc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm_srgb,
                width: width, height: height, mipmapped: false
            )
            colorDesc.textureType = .type2DMultisample
            colorDesc.sampleCount = sampleCount
            colorDesc.usage = [.renderTarget]
            colorDesc.storageMode = .private
            msaaColorTex = device.makeTexture(descriptor: colorDesc)
        } else {
            msaaColorTex = nil
        }

        let depthDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .depth32Float,
            width: width, height: height, mipmapped: false
        )
        if sampleCount > 1 {
            depthDesc.textureType = .type2DMultisample
            depthDesc.sampleCount = sampleCount
        }
        depthDesc.usage = [.renderTarget]
        depthDesc.storageMode = .private
        msaaDepthTex = device.makeTexture(descriptor: depthDesc)
    }

    // MARK: - Geometry Builders

    private static func buildBoxGeometry(halfW w: Float, halfH h: Float, halfD d: Float) -> ([CarouselVertex], [UInt16]) {
        var verts: [CarouselVertex] = []
        var indices: [UInt16] = []

        func addFace(
            tl: SIMD3<Float>, bl: SIMD3<Float>, br: SIMD3<Float>, tr: SIMD3<Float>,
            normal: SIMD3<Float>, faceKind: UInt32
        ) {
            let base = UInt16(verts.count)
            verts.append(CarouselVertex(position: tl, normal: normal, uv: SIMD2(0, 0), faceKind: faceKind))
            verts.append(CarouselVertex(position: bl, normal: normal, uv: SIMD2(0, 1), faceKind: faceKind))
            verts.append(CarouselVertex(position: br, normal: normal, uv: SIMD2(1, 1), faceKind: faceKind))
            verts.append(CarouselVertex(position: tr, normal: normal, uv: SIMD2(1, 0), faceKind: faceKind))
            indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
        }

        // +Z front cover
        addFace(
            tl: SIMD3(-w, h, d), bl: SIMD3(-w, -h, d), br: SIMD3(w, -h, d), tr: SIMD3(w, h, d),
            normal: SIMD3(0, 0, 1), faceKind: 0
        )
        // -Z reverse cover (reads left-to-right when viewed from right side of shelf!)
        addFace(
            tl: SIMD3(w, h, -d), bl: SIMD3(w, -h, -d), br: SIMD3(-w, -h, -d), tr: SIMD3(-w, h, -d),
            normal: SIMD3(0, 0, -1), faceKind: 0
        )
        // -X main CD spine
        addFace(
            tl: SIMD3(-w, h, -d), bl: SIMD3(-w, -h, -d), br: SIMD3(-w, -h, d), tr: SIMD3(-w, h, d),
            normal: SIMD3(-1, 0, 0), faceKind: 1
        )
        // +X secondary CD spine
        addFace(
            tl: SIMD3(w, h, d), bl: SIMD3(w, -h, d), br: SIMD3(w, -h, -d), tr: SIMD3(w, h, -d),
            normal: SIMD3(1, 0, 0), faceKind: 1
        )
        // +Y top cardboard edge
        addFace(
            tl: SIMD3(-w, h, -d), bl: SIMD3(-w, h, d), br: SIMD3(w, h, d), tr: SIMD3(w, h, -d),
            normal: SIMD3(0, 1, 0), faceKind: 2
        )
        // -Y bottom cardboard edge
        addFace(
            tl: SIMD3(-w, -h, d), bl: SIMD3(-w, -h, -d), br: SIMD3(w, -h, -d), tr: SIMD3(w, -h, d),
            normal: SIMD3(0, -1, 0), faceKind: 2
        )

        return (verts, indices)
    }

    private static func buildHaloQuad(halfW w: Float, halfH h: Float, yOffset: Float) -> [CarouselVertex] {
        let n = SIMD3<Float>(0, 0, 1)
        let tl = CarouselVertex(position: SIMD3(-w, h + yOffset, 0), normal: n, uv: SIMD2(0, 0), faceKind: 0)
        let bl = CarouselVertex(position: SIMD3(-w, -h + yOffset, 0), normal: n, uv: SIMD2(0, 1), faceKind: 0)
        let br = CarouselVertex(position: SIMD3(w, -h + yOffset, 0), normal: n, uv: SIMD2(1, 1), faceKind: 0)
        let tr = CarouselVertex(position: SIMD3(w, h + yOffset, 0), normal: n, uv: SIMD2(1, 0), faceKind: 0)
        return [tl, bl, br, tl, br, tr]
    }

    private static func buildContactQuad(halfW w: Float, halfD d: Float, y: Float) -> [CarouselVertex] {
        let n = SIMD3<Float>(0, 1, 0)
        let tl = CarouselVertex(position: SIMD3(-w, y, -d), normal: n, uv: SIMD2(0, 0), faceKind: 0)
        let bl = CarouselVertex(position: SIMD3(-w, y, d), normal: n, uv: SIMD2(0, 1), faceKind: 0)
        let br = CarouselVertex(position: SIMD3(w, y, d), normal: n, uv: SIMD2(1, 1), faceKind: 0)
        let tr = CarouselVertex(position: SIMD3(w, y, -d), normal: n, uv: SIMD2(1, 0), faceKind: 0)
        return [tl, bl, br, tl, br, tr]
    }

    // MARK: - Texture Upload & Procedural Asset Generation

    private static func makeSolidTexture(device: MTLDevice, r: UInt8, g: UInt8, b: UInt8) -> MTLTexture? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm_srgb, width: 2, height: 2, mipmapped: false
        )
        desc.usage = [.shaderRead]
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        let px: [UInt8] = [r, g, b, 255, r, g, b, 255, r, g, b, 255, r, g, b, 255]
        tex.replace(region: MTLRegionMake2D(0, 0, 2, 2), mipmapLevel: 0, withBytes: px, bytesPerRow: 8)
        return tex
    }

    private static func uploadSRGBTexture(
        device: MTLDevice,
        queue: MTLCommandQueue,
        width: Int,
        height: Int,
        pixels: [UInt8],
        mipmapped: Bool
    ) -> MTLTexture? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm_srgb,
            width: width, height: height,
            mipmapped: mipmapped
        )
        desc.usage = [.shaderRead]
        desc.storageMode = device.hasUnifiedMemory ? .shared : .managed
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        pixels.withUnsafeBytes { ptr in
            guard let base = ptr.baseAddress else { return }
            tex.replace(
                region: MTLRegionMake2D(0, 0, width, height),
                mipmapLevel: 0,
                withBytes: base,
                bytesPerRow: width * 4
            )
        }
        if mipmapped, let cb = queue.makeCommandBuffer(), let blit = cb.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: tex)
            blit.endEncoding()
            cb.commit()
        }
        return tex
    }

    private static func uploadLinearAlphaTexture(
        device: MTLDevice,
        queue: MTLCommandQueue,
        width: Int,
        height: Int,
        pixels: [UInt8]
    ) -> MTLTexture? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: width, height: height,
            mipmapped: true
        )
        desc.usage = [.shaderRead]
        desc.storageMode = device.hasUnifiedMemory ? .shared : .managed
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        pixels.withUnsafeBytes { ptr in
            guard let base = ptr.baseAddress else { return }
            tex.replace(
                region: MTLRegionMake2D(0, 0, width, height),
                mipmapLevel: 0,
                withBytes: base,
                bytesPerRow: width * 4
            )
        }
        if let cb = queue.makeCommandBuffer(), let blit = cb.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: tex)
            blit.endEncoding()
            cb.commit()
        }
        return tex
    }

    private static func rasterizeCoverRGBA(_ source: CGImage, side: Int) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let ctx = CGContext(
            data: &pixels,
            width: side, height: side,
            bitsPerComponent: 8, bytesPerRow: side * 4,
            space: srgbSpace, bitmapInfo: rgbaInfo
        ) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(source, in: CGRect(x: 0, y: 0, width: side, height: side))
        return pixels
    }

    private static func sampleDominantEdgeRGB(pixels: [UInt8], side: Int) -> (CGFloat, CGFloat, CGFloat) {
        let grid = 12
        var rSum = 0.0, gSum = 0.0, bSum = 0.0, wSum = 0.0
        for gy in 0..<grid {
            let py = min(side - 1, (gy * side) / grid)
            for gx in 0..<grid {
                let px = min(side - 1, (gx * side) / grid)
                let isEdge = gx <= 1 || gx >= grid - 2
                let w = isEdge ? 3.5 : 0.6
                let i = (py * side + px) * 4
                rSum += Double(pixels[i]) / 255.0 * w
                gSum += Double(pixels[i + 1]) / 255.0 * w
                bSum += Double(pixels[i + 2]) / 255.0 * w
                wSum += w
            }
        }
        guard wSum > 0 else { return (0.86, 0.86, 0.86) }
        return (CGFloat(rSum / wSum), CGFloat(gSum / wSum), CGFloat(bSum / wSum))
    }

    private static func renderSpineRGBA(
        title: String,
        artist: String,
        width: Int,
        height: Int,
        red: CGFloat,
        green: CGFloat,
        blue: CGFloat
    ) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let w = CGFloat(width)
        let h = CGFloat(height)
        guard let ctx = CGContext(
            data: &pixels,
            width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: srgbSpace, bitmapInfo: rgbaInfo
        ) else { return nil }

        let lum = 0.299 * red + 0.587 * green + 0.114 * blue
        let isLight = lum > 0.56
        let fgPrimary = isLight
            ? CGColor(colorSpace: srgbSpace, components: [0.14, 0.14, 0.14, 0.86])!
            : CGColor(colorSpace: srgbSpace, components: [1.0, 1.0, 1.0, 0.90])!
        let fgSecondary = isLight
            ? CGColor(colorSpace: srgbSpace, components: [0.24, 0.24, 0.24, 0.62])!
            : CGColor(colorSpace: srgbSpace, components: [1.0, 1.0, 1.0, 0.62])!

        ctx.setFillColor(CGColor(colorSpace: srgbSpace, components: [red, green, blue, 1.0])!)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))

        let bevelColors = [
            CGColor(colorSpace: srgbSpace, components: [1, 1, 1, isLight ? 0.22 : 0.14])!,
            CGColor(colorSpace: srgbSpace, components: [0, 0, 0, 0])!,
            CGColor(colorSpace: srgbSpace, components: [0, 0, 0, isLight ? 0.12 : 0.24])!,
        ] as CFArray
        if let bevel = CGGradient(colorsSpace: srgbSpace, colors: bevelColors, locations: [0, 0.5, 1]) {
            ctx.drawLinearGradient(
                bevel,
                start: CGPoint(x: 0, y: h * 0.5),
                end: CGPoint(x: w, y: h * 0.5),
                options: []
            )
        }

        ctx.setFillColor(CGColor(colorSpace: srgbSpace, components: [1, 1, 1, isLight ? 0.35 : 0.16])!)
        ctx.fill(CGRect(x: 0, y: 0, width: 2, height: h))
        ctx.setFillColor(CGColor(colorSpace: srgbSpace, components: [0, 0, 0, 0.18])!)
        ctx.fill(CGRect(x: w - 2, y: 0, width: 2, height: h))

        // Top disc emblem (Y-up CGContext: top is y = h)
        let badgeSize: CGFloat = 24
        let badgeRect = CGRect(x: (w - badgeSize) * 0.5, y: h - 22 - badgeSize, width: badgeSize, height: badgeSize)
        ctx.setStrokeColor(fgSecondary)
        ctx.setLineWidth(2.2)
        ctx.strokeEllipse(in: badgeRect)
        ctx.setFillColor(fgSecondary)
        ctx.fillEllipse(in: badgeRect.insetBy(dx: 8.2, dy: 8.2))

        // Vertical spine text reading cleanly top-to-bottom
        let titleFont = CTFontCreateUIFontForLanguage(.system, 18.5, nil)
            ?? CTFontCreateWithName("HelveticaNeue-Medium" as CFString, 18.5, nil)
        let artistFont = CTFontCreateUIFontForLanguage(.system, 16.0, nil)
            ?? CTFontCreateWithName("HelveticaNeue" as CFString, 16.0, nil)

        let combined = NSMutableAttributedString(
            string: title,
            attributes: [
                kCTFontAttributeName as NSAttributedString.Key: titleFont,
                kCTForegroundColorAttributeName as NSAttributedString.Key: fgPrimary,
            ]
        )
        if !artist.isEmpty {
            combined.append(NSAttributedString(
                string: "   \(artist)",
                attributes: [
                    kCTFontAttributeName as NSAttributedString.Key: artistFont,
                    kCTForegroundColorAttributeName as NSAttributedString.Key: fgSecondary,
                ]
            ))
        }

        let maxTextWidth = Double(h - 108)
        let rawLine = CTLineCreateWithAttributedString(combined)
        let line: CTLine
        if CTLineGetTypographicBounds(rawLine, nil, nil, nil) > maxTextWidth {
            let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(
                string: "…",
                attributes: [
                    kCTFontAttributeName as NSAttributedString.Key: artistFont,
                    kCTForegroundColorAttributeName as NSAttributedString.Key: fgSecondary,
                ]
            ))
            line = CTLineCreateTruncatedLine(rawLine, maxTextWidth, .end, ellipsis) ?? rawLine
        } else {
            line = rawLine
        }

        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        CTLineGetTypographicBounds(line, &ascent, &descent, nil)

        ctx.saveGState()
        ctx.translateBy(x: w * 0.5, y: h - 64)
        ctx.rotate(by: -.pi * 0.5)
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: 0, y: -(ascent - descent) * 0.5)
        CTLineDraw(line, ctx)
        ctx.restoreGState()

        return pixels
    }

    private static func makePerimeterShadowTexture(device: MTLDevice, queue: MTLCommandQueue) -> MTLTexture? {
        let size = 256
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        guard let ctx = CGContext(
            data: &pixels, width: size, height: size,
            bitsPerComponent: 8, bytesPerRow: size * 4,
            space: srgbSpace, bitmapInfo: rgbaInfo
        ) else { return nil }

        let inset = CGFloat(size) * 0.12
        let coreRect = CGRect(
            x: inset,
            y: inset + CGFloat(size) * 0.015,
            width: CGFloat(size) - inset * 2,
            height: CGFloat(size) - inset * 2
        )
        let corner = coreRect.width * 0.02
        let path = CGPath(roundedRect: coreRect, cornerWidth: corner, cornerHeight: corner, transform: nil)

        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -5),
            blur: 20,
            color: CGColor(colorSpace: srgbSpace, components: [0, 0, 0, 0.85])!
        )
        ctx.setFillColor(CGColor(colorSpace: srgbSpace, components: [0, 0, 0, 0.92])!)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.restoreGState()

        // Punch out interior so only the soft outer perimeter shadow ring remains
        ctx.saveGState()
        ctx.setBlendMode(.clear)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.restoreGState()

        return uploadLinearAlphaTexture(device: device, queue: queue, width: size, height: size, pixels: pixels)
    }

    private static func makeContactShadowTexture(device: MTLDevice, queue: MTLCommandQueue) -> MTLTexture? {
        let width = 256
        let height = 128
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let ctx = CGContext(
            data: &pixels, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: srgbSpace, bitmapInfo: rgbaInfo
        ) else { return nil }

        let colors = [
            CGColor(colorSpace: srgbSpace, components: [0, 0, 0, 0.52])!,
            CGColor(colorSpace: srgbSpace, components: [0, 0, 0, 0.20])!,
            CGColor(colorSpace: srgbSpace, components: [0, 0, 0, 0.00])!,
        ] as CFArray
        if let gradient = CGGradient(colorsSpace: srgbSpace, colors: colors, locations: [0.0, 0.48, 1.0]) {
            ctx.saveGState()
            ctx.translateBy(x: CGFloat(width) * 0.5, y: CGFloat(height) * 0.5)
            ctx.scaleBy(x: 1.0, y: CGFloat(height) / CGFloat(width))
            ctx.drawRadialGradient(
                gradient,
                startCenter: .zero, startRadius: 0,
                endCenter: .zero, endRadius: CGFloat(width) * 0.5,
                options: []
            )
            ctx.restoreGState()
        }
        return uploadLinearAlphaTexture(device: device, queue: queue, width: width, height: height, pixels: pixels)
    }

    // MARK: - Inline Metal Shading Language (Studio-Lit 3D Digipak + Shadows)

    private static let mslSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct VertexIn {
        float3 position;
        float3 normal;
        float2 uv;
        uint faceKind;
        uint _pad;
    };

    struct BoxUniforms {
        float4x4 mvp;
        float4x4 model;
        float4 edgeColor;
        float4 cameraPosAndOpacity;
    };

    struct ShadowUniforms {
        float4x4 mvp;
        float alpha;
        float _pad0;
        float _pad1;
        float _pad2;
    };

    struct BoxOut {
        float4 position [[position]];
        float3 worldPos;
        float3 worldNormal;
        float2 uv;
        uint faceKind [[flat]];
    };

    struct ShadowOut {
        float4 position [[position]];
        float2 uv;
    };

    vertex BoxOut boxVertex(const device VertexIn *verts [[buffer(0)]],
                            constant BoxUniforms &u [[buffer(1)]],
                            uint vid [[vertex_id]]) {
        VertexIn v = verts[vid];
        BoxOut o;
        float4 wp = u.model * float4(v.position, 1.0);
        o.position = u.mvp * float4(v.position, 1.0);
        o.worldPos = wp.xyz;
        o.worldNormal = normalize((u.model * float4(v.normal, 0.0)).xyz);
        o.uv = v.uv;
        o.faceKind = v.faceKind;
        return o;
    }

    fragment float4 boxFragment(BoxOut in [[stage_in]],
                                constant BoxUniforms &u [[buffer(1)]],
                                texture2d<float> coverTex [[texture(0)]],
                                texture2d<float> spineTex [[texture(1)]],
                                sampler samp [[sampler(0)]]) {
        float3 albedo;
        float specStrength = 0.09;
        if (in.faceKind == 0) {
            albedo = coverTex.sample(samp, in.uv).rgb;
        } else if (in.faceKind == 1) {
            albedo = spineTex.sample(samp, in.uv).rgb;
            specStrength = 0.14;
        } else {
            albedo = u.edgeColor.rgb;
            specStrength = 0.04;
        }

        // Studio 3-point lighting matching authentic physical cardboard sleeve sheen
        float3 N = normalize(in.worldNormal);
        float3 V = normalize(u.cameraPosAndOpacity.xyz - in.worldPos);
        float3 L1 = normalize(float3(0.22, 0.28, 0.93));
        float3 L2 = normalize(float3(-0.42, 0.14, 0.89));

        float d1 = max(dot(N, L1), 0.0);
        float d2 = max(dot(N, L2), 0.0);
        float light = 0.72 + 0.28 * d1 + 0.13 * d2;

        float3 H1 = normalize(L1 + V);
        float spec = pow(max(dot(N, H1), 0.0), 28.0) * specStrength;

        // Ultra-subtle tactile cardboard edge highlight around cover perimeter
        float edgeDist = min(min(in.uv.x, 1.0 - in.uv.x), min(in.uv.y, 1.0 - in.uv.y));
        float bevel = (1.0 - smoothstep(0.0, 0.014, edgeDist)) * 0.035;

        float3 color = albedo * light + float3(spec + bevel);
        float a = u.cameraPosAndOpacity.w;
        // Premultiplied alpha output for seamless compositing on transparent CAMetalLayer
        return float4(color * a, a);
    }

    vertex ShadowOut shadowVertex(const device VertexIn *verts [[buffer(0)]],
                                  constant ShadowUniforms &u [[buffer(1)]],
                                  uint vid [[vertex_id]]) {
        VertexIn v = verts[vid];
        ShadowOut o;
        o.position = u.mvp * float4(v.position, 1.0);
        o.uv = v.uv;
        return o;
    }

    fragment float4 shadowFragment(ShadowOut in [[stage_in]],
                                   constant ShadowUniforms &u [[buffer(1)]],
                                   texture2d<float> shadowTex [[texture(0)]],
                                   sampler samp [[sampler(0)]]) {
        float a = shadowTex.sample(samp, in.uv).a * u.alpha;
        // Premultiplied pure black shadow
        return float4(0.0, 0.0, 0.0, a);
    }
    """
}

// MARK: - SIMD 3D Math Helpers

private enum CarouselMath {
    static func perspective(fovYRadians: Float, aspect: Float, near: Float, far: Float) -> simd_float4x4 {
        let ys = 1.0 / tanf(fovYRadians * 0.5)
        let xs = ys / max(0.001, aspect)
        let zs = far / (near - far)
        let zw = (far * near) / (near - far)
        return simd_float4x4(
            SIMD4<Float>(xs, 0, 0, 0),
            SIMD4<Float>(0, ys, 0, 0),
            SIMD4<Float>(0, 0, zs, -1),
            SIMD4<Float>(0, 0, zw, 0)
        )
    }

    static func translation(_ x: Float, _ y: Float, _ z: Float) -> simd_float4x4 {
        simd_float4x4(
            SIMD4<Float>(1, 0, 0, 0),
            SIMD4<Float>(0, 1, 0, 0),
            SIMD4<Float>(0, 0, 1, 0),
            SIMD4<Float>(x, y, z, 1)
        )
    }

    static func modelMatrix(x: Float, z: Float, yaw: Float, scale: Float) -> simd_float4x4 {
        let c = cosf(yaw) * scale
        let s = sinf(yaw) * scale
        return simd_float4x4(
            SIMD4<Float>(c, 0, -s, 0),
            SIMD4<Float>(0, scale, 0, 0),
            SIMD4<Float>(s, 0, c, 0),
            SIMD4<Float>(x, 0, z, 1)
        )
    }

    /// Exact ray-AABB intersection in local box space `[-halfExtents, +halfExtents]`.
    static func intersectRayBox(
        origin: SIMD3<Float>,
        dir: SIMD3<Float>,
        halfExtents: SIMD3<Float>
    ) -> Float? {
        var tMin: Float = 0.001
        var tMax: Float = 100.0
        for axis in 0..<3 {
            let o = origin[axis]
            let d = dir[axis]
            let h = halfExtents[axis]
            if abs(d) < 1e-6 {
                if o < -h || o > h { return nil }
            } else {
                var t1 = (-h - o) / d
                var t2 = (h - o) / d
                if t1 > t2 { swap(&t1, &t2) }
                tMin = max(tMin, t1)
                tMax = min(tMax, t2)
                if tMin > tMax { return nil }
            }
        }
        return tMin
    }
}

// MARK: - Home 3D Album Carousel View

struct HomeAlbumCarousel: View {
    let albums: [HomeCarouselAlbum]
    var loadingAlbumID: Int? = nil
    let onOpenAlbum: (Int) -> Void
    let onPlayAlbum: (Int) -> Void

    @StateObject private var physics = AlbumCarouselPhysics()
    @Environment(\.colorScheme) private var colorScheme

    private let stageHeight: CGFloat = 385

    var body: some View {
        VStack(spacing: 0) {
            Album3DCarouselStage(
                physics: physics,
                albums: albums,
                isDark: colorScheme == .dark,
                onActivateCenterAlbum: onPlayAlbum
            )
            .frame(maxWidth: .infinity)
            .frame(height: stageHeight)

            if albums.indices.contains(physics.settledIndex) {
                let current = albums[physics.settledIndex]
                VStack(spacing: 4) {
                    Button {
                        onOpenAlbum(current.id)
                    } label: {
                        VStack(spacing: 3) {
                            Text(current.name)
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if !current.artistName.isEmpty {
                                Text(current.artistName)
                                    .font(.system(size: 14.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("查看专辑详情")
                    .id(current.id)
                    .transition(.opacity)

                    HStack(spacing: 12) {
                        Button {
                            onPlayAlbum(current.id)
                        } label: {
                            Group {
                                if loadingAlbumID == current.id {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 15.5, weight: .semibold))
                                        .foregroundStyle(.primary.opacity(0.85))
                                }
                            }
                            .frame(width: 36, height: 30)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.pressable)
                        .disabled(loadingAlbumID != nil)
                        .accessibilityLabel("播放专辑 \(current.name)")
                        .help("从第一首沉浸播放")
                    }
                    .padding(.top, 2)
                }
                .opacity(physics.isSettled ? 1 : 0)
                .scaleEffect(physics.isSettled ? 1 : 0.96)
                .animation(.easeOut(duration: 0.18), value: physics.isSettled)
                .animation(.easeOut(duration: 0.16), value: physics.settledIndex)
                .padding(.horizontal, 24)
                .frame(height: 82, alignment: .top)
            }
        }
        .padding(.top, 2)
        .onAppear { physics.syncItemCount(albums.count) }
        .onChange(of: albums.count) { _, count in
            physics.syncItemCount(count)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("专辑轮播")
        .accessibilityIdentifier("homeAlbumCarousel")
    }
}

// MARK: - Raw CAMetalLayer NSView Host (True 120 Hz, Zero SceneKit, Zero Main-Thread Stalls)

private struct Album3DCarouselStage: NSViewRepresentable {
    let physics: AlbumCarouselPhysics
    let albums: [HomeCarouselAlbum]
    let isDark: Bool
    let onActivateCenterAlbum: (Int) -> Void

    func makeNSView(context: Context) -> CarouselMetalSurfaceView {
        CarouselMetalSurfaceView(frame: .zero)
    }

    func updateNSView(_ nsView: CarouselMetalSurfaceView, context: Context) {
        nsView.configure(
            physics: physics,
            albums: albums,
            isDark: isDark,
            onActivateCenterAlbum: onActivateCenterAlbum
        )
    }

    static func dismantleNSView(_ nsView: CarouselMetalSurfaceView, coordinator: ()) {
        nsView.tearDown()
    }
}

@MainActor
private final class CarouselMetalSurfaceView: NSView {
    private let engine = CarouselMetalEngine.shared
    private let metalLayer = CAMetalLayer()

    private weak var physics: AlbumCarouselPhysics?
    private var albums: [HomeCarouselAlbum] = []
    private var albumIDs: [Int] = []
    private var texturesByAlbumID: [Int: CarouselAlbumTextures] = [:]
    private var loadTasks: [Int: Task<Void, Never>] = [:]
    private var isDark = false
    private var onActivateCenterAlbum: ((Int) -> Void)?
    private var idleRenderScheduled = false

    // Input state
    private var mouseDownPoint: CGPoint?
    private var isPointerDragging = false
    private var caughtMidFlight = false
    private var isTrackpadSwiping = false
    private var isTrackpadVerticalLocked = false
    private var suppressTrackpadMomentum = false
    private var trackpadAccumulatedX: CGFloat = 0

    // Camera & shelf constants
    private static let dragPixelsPerCard: CGFloat = 216
    private static let cameraY: Float = 0.028
    private static let cameraFovDegrees: Float = 35.0
    private static let boxHalfExtents = SIMD3<Float>(0.5, 0.5, 0.044)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        metalLayer.device = engine.device
        metalLayer.pixelFormat = .bgra8Unorm_srgb
        metalLayer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metalLayer.framebufferOnly = true
        metalLayer.isOpaque = false
        metalLayer.backgroundColor = NSColor.clear.cgColor
        metalLayer.presentsWithTransaction = false
        metalLayer.displaySyncEnabled = true
        metalLayer.maximumDrawableCount = 3
        wantsLayer = true
    }

    override func makeBackingLayer() -> CALayer {
        metalLayer
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func configure(
        physics: AlbumCarouselPhysics,
        albums: [HomeCarouselAlbum],
        isDark: Bool,
        onActivateCenterAlbum: @escaping (Int) -> Void
    ) {
        let appearanceChanged = self.isDark != isDark
        self.physics = physics
        self.isDark = isDark
        self.onActivateCenterAlbum = onActivateCenterAlbum

        physics.onFrame = { [weak self] in
            self?.submitFrame(force: false)
        }
        if window != nil {
            physics.attach(to: self)
        }

        let nextIDs = albums.map(\.id)
        let listChanged = nextIDs != albumIDs
        if listChanged {
            self.albums = albums
            self.albumIDs = nextIDs
            refreshTextureRequests()
        }
        if (appearanceChanged || listChanged || !physics.isAnimating) && !physics.isAnimating {
            scheduleIdleRender()
        }
    }

    func tearDown() {
        for task in loadTasks.values { task.cancel() }
        loadTasks.removeAll()
        physics?.onFrame = nil
        physics?.attach(to: nil)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateMetalDrawableSize()
        physics?.attach(to: window != nil ? self : nil)
        if window != nil {
            scheduleIdleRender()
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateMetalDrawableSize()
        if physics?.isAnimating != true {
            scheduleIdleRender()
        }
    }

    override func layout() {
        super.layout()
        updateMetalDrawableSize()
        if physics?.isAnimating != true {
            scheduleIdleRender()
        }
    }

    private func updateMetalDrawableSize() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        metalLayer.contentsScale = scale
        let w = max(2.0, (bounds.width * scale).rounded())
        let h = max(2.0, (bounds.height * scale).rounded())
        let nextSize = CGSize(width: w, height: h)
        if metalLayer.drawableSize != nextSize {
            metalLayer.drawableSize = nextSize
        }
    }

    // MARK: - Background Texture Loading (Zero Main-Thread Blocking)

    private func refreshTextureRequests() {
        let validIDs = Set(albums.map(\.id))
        for (id, task) in loadTasks where !validIDs.contains(id) {
            task.cancel()
            loadTasks.removeValue(forKey: id)
        }

        for album in albums {
            if let cached = engine.cachedTextures(for: album) {
                texturesByAlbumID[album.id] = cached
                continue
            }
            guard texturesByAlbumID[album.id] == nil,
                  loadTasks[album.id] == nil,
                  let url = album.coverURL else { continue }

            let albumID = album.id
            let albumName = album.name
            let artistName = album.artistName
            let engine = self.engine

            loadTasks[albumID] = Task { @MainActor [weak self] in
                defer { self?.loadTasks[albumID] = nil }
                let image = await ImageCache.shared.image(for: url)
                guard !Task.isCancelled, let image,
                      let sourceCG = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }

                let prepared = await Task.detached(priority: .utility) {
                    engine.prepareTextures(
                        albumID: albumID,
                        title: albumName,
                        artist: artistName,
                        sourceCG: sourceCG
                    )
                }.value

                guard !Task.isCancelled, let self, let prepared else { return }
                self.texturesByAlbumID[albumID] = prepared
                if self.physics?.isAnimating != true {
                    self.scheduleIdleRender()
                }
            }
        }
    }

    // MARK: - 120 Hz Frame Snapshot Generation (< 0.05 ms on Main Thread)

    private func scheduleIdleRender() {
        guard !idleRenderScheduled else { return }
        idleRenderScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.idleRenderScheduled = false
            guard self.physics?.isAnimating != true else { return }
            self.submitFrame(force: true)
        }
    }

    private func currentCameraParams() -> (aspect: Float, cameraPos: SIMD3<Float>, viewProj: simd_float4x4) {
        let aspect = bounds.height > 1 ? Float(bounds.width / bounds.height) : 2.6
        let zDist: Float = aspect < 2.6 ? 2.82 : 2.52
        let camPos = SIMD3<Float>(0, Self.cameraY, zDist)
        let proj = CarouselMath.perspective(
            fovYRadians: Self.cameraFovDegrees * .pi / 180.0,
            aspect: aspect,
            near: 0.1,
            far: 30.0
        )
        let view = CarouselMath.translation(-camPos.x, -camPos.y, -camPos.z)
        return (aspect, camPos, proj * view)
    }

    private func submitFrame(force: Bool) {
        guard window != nil,
              !isHiddenOrHasHiddenAncestor,
              bounds.width >= 2, bounds.height >= 2,
              let physics, !albums.isEmpty,
              let fallbackCover = isDark ? engine.darkPlaceholderCover : engine.lightPlaceholderCover,
              let fallbackSpine = isDark ? engine.darkPlaceholderSpine : engine.lightPlaceholderSpine else {
            return
        }

        updateMetalDrawableSize()
        let (aspect, camPos, vp) = currentCameraParams()
        let progress = physics.progress
        let f = Float(physics.foldFactor)

        let halfPi = Float.pi * 0.5
        let leftOpenYaw: Float = 60.0 * .pi / 180.0
        let rightOpenYaw: Float = 120.0 * .pi / 180.0

        let tanHalfFov = tanf((Self.cameraFovDegrees * 0.5) * .pi / 180.0)
        let shelfDist = max(1.0, camPos.z + 0.16)
        let visibleHalfW = shelfDist * tanHalfFov * aspect
        let fadeStart = visibleHalfW * 0.80
        let fadeEnd = visibleHalfW * 1.04
        let cullX = visibleHalfW * 1.15

        let baseHaloAlpha: Float = isDark ? 0.26 : 0.14
        let baseContactAlpha: Float = isDark ? 0.26 : 0.13
        let haloFoldAtten: Float = 1.0 - f * 0.72
        let fallbackEdge = isDark
            ? SIMD4<Float>(0.03, 0.03, 0.035, 1)
            : SIMD4<Float>(0.64, 0.64, 0.66, 1)

        var items: [AlbumDrawInstance] = []
        items.reserveCapacity(14)

        for index in albums.indices {
            let d = Float(Double(index) - progress)
            let absD = abs(d)
            if absD > 7.0 { continue }

            let xFolded = d * 0.38
            let xOpen = d * 0.56 + tanhf(d * 1.48) * 0.44
            let posX = xOpen * (1 - f) + xFolded * f
            let absX = abs(posX)
            if absX > cullX { continue }

            let centerBell = expf(-d * d * 2.5)
            let zOpen: Float = -0.22 + 0.58 * centerBell
            let zFolded: Float = -0.10 - min(0.28, absD * absD * 0.012)
            let posZ = zOpen * (1 - f) + zFolded * f

            let openSpread = 1.0 - expf(-d * d * 3.2)
            let yawOpen = d < 0 ? (leftOpenYaw * openSpread) : (rightOpenYaw * openSpread)
            let yaw = yawOpen * (1 - f) + halfPi * f

            let scaleOpen: Float = 0.96 + 0.10 * centerBell
            let scale = scaleOpen * (1 - f) + 0.98 * f

            let edgeOpacity: Float
            if absX <= fadeStart {
                edgeOpacity = 1.0
            } else if absX >= fadeEnd {
                continue
            } else {
                let t = (absX - fadeStart) / max(0.001, fadeEnd - fadeStart)
                edgeOpacity = 1.0 - (t * t * (3.0 - 2.0 * t))
            }

            let album = albums[index]
            let tex = texturesByAlbumID[album.id]
            let centerEmphasis: Float = 0.65 + 0.35 * centerBell

            items.append(AlbumDrawInstance(
                model: CarouselMath.modelMatrix(x: posX, z: posZ, yaw: yaw, scale: scale),
                posX: posX,
                opacity: edgeOpacity,
                haloAlpha: baseHaloAlpha * haloFoldAtten * centerEmphasis,
                contactAlpha: baseContactAlpha,
                cover: tex?.cover ?? fallbackCover,
                spine: tex?.spine ?? fallbackSpine,
                edgeColor: tex?.edgeColor ?? fallbackEdge
            ))
        }

        // Front-to-back sort (smallest |posX| first -> hero draws first for early-Z rejection!)
        items.sort { abs($0.posX) < abs($1.posX) }

        let snapshot = CarouselRenderSnapshot(
            surface: metalLayer,
            drawableSize: metalLayer.drawableSize,
            viewProjection: vp,
            cameraPos: camPos,
            items: items
        )
        engine.submit(snapshot, force: force)
    }

    // MARK: - Analytic 3D Ray-OBB Hit Testing (0.005 ms, Pixel-Exact)

    private func hitTestAlbumIndex(at point: CGPoint) -> Int? {
        guard let physics, bounds.width > 1, bounds.height > 1 else { return nil }
        let (_, _, vp) = currentCameraParams()
        let invVP = vp.inverse

        let ndcX = Float(point.x / bounds.width) * 2.0 - 1.0
        let ndcY = Float(point.y / bounds.height) * 2.0 - 1.0

        let nearClip = invVP * SIMD4<Float>(ndcX, ndcY, 0.0, 1.0)
        let farClip = invVP * SIMD4<Float>(ndcX, ndcY, 1.0, 1.0)
        guard abs(nearClip.w) > 1e-6, abs(farClip.w) > 1e-6 else { return nil }

        let rayOrigin = SIMD3<Float>(nearClip.x, nearClip.y, nearClip.z) / nearClip.w
        let farPoint = SIMD3<Float>(farClip.x, farClip.y, farClip.z) / farClip.w
        let rayDir = simd_normalize(farPoint - rayOrigin)

        let progress = physics.progress
        let f = Float(physics.foldFactor)
        let halfPi = Float.pi * 0.5
        let leftOpenYaw: Float = 60.0 * .pi / 180.0
        let rightOpenYaw: Float = 120.0 * .pi / 180.0

        var bestIndex: Int?
        var bestT: Float = .greatestFiniteMagnitude

        for index in albums.indices {
            let d = Float(Double(index) - progress)
            let absD = abs(d)
            if absD > 7.0 { continue }

            let xFolded = d * 0.38
            let xOpen = d * 0.56 + tanhf(d * 1.48) * 0.44
            let posX = xOpen * (1 - f) + xFolded * f
            let centerBell = expf(-d * d * 2.5)
            let zOpen: Float = -0.22 + 0.58 * centerBell
            let zFolded: Float = -0.10 - min(0.28, absD * absD * 0.012)
            let posZ = zOpen * (1 - f) + zFolded * f
            let openSpread = 1.0 - expf(-d * d * 3.2)
            let yawOpen = d < 0 ? (leftOpenYaw * openSpread) : (rightOpenYaw * openSpread)
            let yaw = yawOpen * (1 - f) + halfPi * f
            let scaleOpen: Float = 0.96 + 0.10 * centerBell
            let scale = scaleOpen * (1 - f) + 0.98 * f

            let model = CarouselMath.modelMatrix(x: posX, z: posZ, yaw: yaw, scale: scale)
            let invModel = model.inverse
            let localOrigin4 = invModel * SIMD4<Float>(rayOrigin, 1.0)
            let localDir4 = invModel * SIMD4<Float>(rayDir, 0.0)
            let localOrigin = SIMD3<Float>(localOrigin4.x, localOrigin4.y, localOrigin4.z)
            let localDir = SIMD3<Float>(localDir4.x, localDir4.y, localDir4.z)

            if let t = CarouselMath.intersectRayBox(
                origin: localOrigin,
                dir: localDir,
                halfExtents: Self.boxHalfExtents
            ), t < bestT {
                bestT = t
                bestIndex = index
            }
        }
        return bestIndex
    }

    // MARK: - Mouse / Trackpad Interaction (Drag, Flick, Mid-Drag Reversal, 3D Click)

    override func mouseDown(with event: NSEvent) {
        guard let physics else { return }
        let pt = convert(event.locationInWindow, from: nil)
        mouseDownPoint = pt
        isPointerDragging = false
        caughtMidFlight = physics.isAnimating
        if caughtMidFlight {
            physics.catchMidFlight()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let physics, let origin = mouseDownPoint else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let dx = pt.x - origin.x
        let dy = pt.y - origin.y
        if !isPointerDragging {
            guard abs(dx) > 4, abs(dx) >= abs(dy) * 0.8 else { return }
            isPointerDragging = true
            physics.beginDrag(timestamp: event.timestamp)
        }
        physics.updateDrag(translationX: dx, step: Self.dragPixelsPerCard, timestamp: event.timestamp)
    }

    override func mouseUp(with event: NSEvent) {
        guard let physics, let origin = mouseDownPoint else { return }
        let pt = convert(event.locationInWindow, from: nil)
        mouseDownPoint = nil

        if isPointerDragging {
            isPointerDragging = false
            caughtMidFlight = false
            physics.endDrag(timestamp: event.timestamp)
            return
        }

        let moved = hypot(pt.x - origin.x, pt.y - origin.y)
        guard moved <= 6, let hitIndex = hitTestAlbumIndex(at: pt) else {
            if caughtMidFlight {
                physics.select(index: Int(physics.progress.rounded()))
            }
            caughtMidFlight = false
            return
        }

        let isAlreadyCentered = !caughtMidFlight
            && physics.isSettled
            && hitIndex == physics.settledIndex
            && abs(physics.progress - Double(hitIndex)) < 0.05
        caughtMidFlight = false

        if isAlreadyCentered, albums.indices.contains(hitIndex) {
            onActivateCenterAlbum?(albums[hitIndex].id)
        } else {
            physics.select(index: hitIndex)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard let physics, event.hasPreciseScrollingDeltas else {
            nextResponder?.scrollWheel(with: event)
            return
        }

        if event.momentumPhase != [] {
            if suppressTrackpadMomentum {
                if event.momentumPhase.contains(.ended) || event.momentumPhase.contains(.cancelled) {
                    suppressTrackpadMomentum = false
                }
                return
            }
            nextResponder?.scrollWheel(with: event)
            return
        }

        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY

        if event.phase.contains(.began) {
            suppressTrackpadMomentum = false
            isTrackpadVerticalLocked = false
            if abs(dx) > abs(dy) * 1.1 && abs(dx) > 0.2 {
                isTrackpadSwiping = true
                trackpadAccumulatedX = dx
                physics.beginDrag(timestamp: event.timestamp)
                physics.updateDrag(translationX: trackpadAccumulatedX, step: Self.dragPixelsPerCard, timestamp: event.timestamp)
                return
            } else {
                if abs(dy) > abs(dx) * 1.1 && abs(dy) > 0.5 {
                    isTrackpadVerticalLocked = true
                }
                isTrackpadSwiping = false
                nextResponder?.scrollWheel(with: event)
                return
            }
        }

        if event.phase.contains(.changed) {
            if !isTrackpadSwiping && !isTrackpadVerticalLocked {
                if abs(dx) > abs(dy) * 1.25 && abs(dx) > 0.4 {
                    isTrackpadSwiping = true
                    suppressTrackpadMomentum = false
                    trackpadAccumulatedX = 0
                    physics.beginDrag(timestamp: event.timestamp)
                } else if abs(dy) > abs(dx) * 1.25 && abs(dy) > 0.8 {
                    isTrackpadVerticalLocked = true
                }
            }
            if isTrackpadSwiping {
                trackpadAccumulatedX += dx
                physics.updateDrag(translationX: trackpadAccumulatedX, step: Self.dragPixelsPerCard, timestamp: event.timestamp)
                return
            }
            nextResponder?.scrollWheel(with: event)
            return
        }

        if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            isTrackpadVerticalLocked = false
            if isTrackpadSwiping {
                isTrackpadSwiping = false
                suppressTrackpadMomentum = true
                trackpadAccumulatedX = 0
                physics.endDrag(timestamp: event.timestamp)
                return
            }
            nextResponder?.scrollWheel(with: event)
            return
        }

        nextResponder?.scrollWheel(with: event)
    }
}
#endif
