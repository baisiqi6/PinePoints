import AppKit
import Metal
import OSLog
import QuartzCore
import PineCore

enum AtlasSprite: Int {
    case dayTree, nightTree
    case customDayTree, customNightTree
    case candle, star, snow, pine, fallbackStar
    case sparkle, comet, mist, firstFlake
}

struct AtlasTile {
    let bounds: CGRect
    /// Bottom-left UV followed by the UV displacement to the top-right.
    let uv: SIMD4<Float>
    let art: SpriteArt
}

private struct MetalAtlas {
    let texture: MTLTexture
    let tiles: [[AtlasTile?]]

    @MainActor
    init?(device: MTLDevice, art: TreeArtRenderer) {
        let variants = [art.atlas(scale: 2), art.atlas(scale: 3), art.pixelAtlas()].map { source -> [Sprite?] in
            [source.day, source.night, source.customDay, source.customNight] + source.beams + [source.fallbackStar,
                    source.sparkle, source.comet, source.mist] + source.flakes.map(Optional.some)
        }
        let size = 1024
        let gutter = 2
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: size, height: size, mipmapped: false
        )
        descriptor.storageMode = device.hasUnifiedMemory ? .shared : .managed
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }

        // Pack the tallest sprites together so the large custom PNGs leave room for the effects.
        let sprites = variants.flatMap { $0 }.compactMap { $0 }.sorted {
            ($0.image.height, $0.image.width) > ($1.image.height, $1.image.width)
        }
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        var packed: [ObjectIdentifier: SIMD4<Float>] = [:]
        var x = gutter
        var y = gutter
        var rowHeight = 0
        for sprite in sprites {
            let image = sprite.image
            let id = ObjectIdentifier(image)
            // Backing-scale variants and an omitted custom night sprite share their image data.
            if packed[id] != nil { continue }
            if x + image.width + gutter > size {
                x = gutter
                y += rowHeight + gutter
                rowHeight = 0
            }
            guard x + image.width + gutter <= size, y + image.height + gutter <= size,
                  let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data),
                  image.bitsPerPixel == 32, CFDataGetLength(data) >= image.bytesPerRow * image.height
            else { return nil }
            pixels.withUnsafeMutableBufferPointer { destination in
                for row in 0..<image.height {
                    let offset = ((y + row) * size + x) * 4
                    destination.baseAddress!.advanced(by: offset)
                        .update(from: bytes.advanced(by: row * image.bytesPerRow), count: image.width * 4)
                }
            }
            packed[id] = SIMD4(Float(x) / Float(size), Float(y + image.height) / Float(size),
                              Float(image.width) / Float(size), -Float(image.height) / Float(size))
            x += image.width + gutter
            rowHeight = max(rowHeight, image.height)
        }
        pixels.withUnsafeBytes { source in
            texture.replace(region: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0,
                            withBytes: source.baseAddress!, bytesPerRow: size * 4)
        }
        self.texture = texture
        tiles = variants.map { variant in
            variant.map { sprite in
                guard let sprite, let uv = packed[ObjectIdentifier(sprite.image)] else { return nil }
                return AtlasTile(bounds: sprite.bounds, uv: uv, art: sprite.art)
            }
        }
    }
}

/// These four SIMD vectors match Instance in MetalShaders.
struct MetalInstance: Equatable {
    let rect: SIMD4<Float>
    let basis: SIMD4<Float>
    let parameters: SIMD4<Float>
    let color: SIMD4<Float>
}

private struct FrameUniforms: Equatable {
    let viewport: SIMD2<Float>
    let padding: SIMD2<Float> // x is the procedural pixel size in points.
    let exclusion: SIMD4<Float>
}

@MainActor
final class MetalRenderer {
    private static let log = Logger(subsystem: "app.pinepoints.macos", category: "metal")

    let device: MTLDevice
    fileprivate let queue: MTLCommandQueue
    fileprivate let sprites: MTLRenderPipelineState
    fileprivate let pixelSprites: MTLRenderPipelineState
    fileprivate let backShapes: MTLRenderPipelineState
    fileprivate let additiveShapes: MTLRenderPipelineState
    fileprivate let frontShapes: MTLRenderPipelineState
    private var atlas: MetalAtlas
    private(set) var atlasVersion = 0

    init?(art: TreeArtRenderer) {
        assert(MemoryLayout<FrameUniforms>.stride == 32)
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            Self.log.error("Metal device or command queue unavailable")
            return nil
        }
        do {
            let library = try device.makeLibrary(source: MetalShaders.source, options: nil)
            guard let atlas = MetalAtlas(device: device, art: art) else { return nil }
            sprites = try Self.pipeline(device, library, fragment: "spriteFragment")
            pixelSprites = try Self.pipeline(device, library, fragment: "pixelSpriteFragment")
            backShapes = try Self.pipeline(device, library, fragment: "shapeFragment")
            additiveShapes = try Self.pipeline(device, library, fragment: "shapeFragment", additive: true)
            frontShapes = backShapes
            self.atlas = atlas
            self.device = device
            self.queue = queue
        } catch {
            Self.log.error("Metal renderer could not start: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    func refreshAtlas(art: TreeArtRenderer) {
        guard let updated = MetalAtlas(device: device, art: art) else {
            Self.log.warning("Could not refresh the sprite atlas")
            return
        }
        atlas = updated
        atlasVersion += 1
    }

    fileprivate var texture: MTLTexture { atlas.texture }

    func tiles(for scale: CGFloat, isPixel: Bool) -> [AtlasTile?] {
        atlas.tiles[isPixel ? 2 : (scale > 2 ? 1 : 0)]
    }

    private static func pipeline(_ device: MTLDevice, _ library: MTLLibrary,
                                 fragment: String, additive: Bool = false) throws -> MTLRenderPipelineState {
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = additive ? "Additive optics" : fragment
        descriptor.vertexFunction = library.makeFunction(name: "quadVertex")
        descriptor.fragmentFunction = library.makeFunction(name: fragment)
        let output = descriptor.colorAttachments[0]!
        output.pixelFormat = .bgra8Unorm
        output.isBlendingEnabled = true
        output.sourceRGBBlendFactor = .one
        output.destinationRGBBlendFactor = additive ? .one : .oneMinusSourceAlpha
        output.sourceAlphaBlendFactor = .one
        output.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        return try device.makeRenderPipelineState(descriptor: descriptor)
    }
}

@MainActor
private final class MetalFrameSlot {
    private let device: MTLDevice
    let available = DispatchSemaphore(value: 1)
    private var instances: MTLBuffer?
    private var snow: MTLBuffer?

    init(device: MTLDevice) { self.device = device }

    func upload(batches: [[MetalInstance]], snow: [Float]) ->
        (instances: MTLBuffer, snow: MTLBuffer)? {
        let stride = MemoryLayout<MetalInstance>.stride
        let length = batches.reduce(0) { $0 + $1.count } * stride
        guard let instanceBuffer = buffer(for: length, reusing: instances),
              let snowBuffer = buffer(for: snow.count * MemoryLayout<Float>.stride, reusing: self.snow)
        else { return nil }
        instances = instanceBuffer
        self.snow = snowBuffer
        var offset = 0
        for batch in batches where !batch.isEmpty {
            batch.withUnsafeBytes { bytes in
                instanceBuffer.contents().advanced(by: offset).copyMemory(from: bytes.baseAddress!, byteCount: bytes.count)
                offset += bytes.count
            }
        }
        if !snow.isEmpty {
            snow.withUnsafeBytes { bytes in
                snowBuffer.contents().copyMemory(from: bytes.baseAddress!, byteCount: bytes.count)
            }
        }
        return (instanceBuffer, snowBuffer)
    }

    private func buffer(for length: Int, reusing old: MTLBuffer?) -> MTLBuffer? {
        if let old, old.length >= length { return old }
        return device.makeBuffer(length: max(256, length * 2), options: .storageModeShared)
    }
}

@MainActor
final class MetalOverlayView: NSView {
    private let metalLayer = CAMetalLayer()
    private let renderer: MetalRenderer
    private let backingScale: CGFloat
    private let screenFrame: CGRect
    private let slots: [MetalFrameSlot]
    private var nextSlot = 0
    private var painter: ScenePainter
    private var previous = SceneDraws()
    private var previousUniforms: FrameUniforms?
    private var previousAtlas = -1
    private var snowSamples: [Float] = []
    private var snowRevision = 0
    private var previousSnowRevision = -1
    private var retryCount = 0

    var needsFrame: Bool { retryCount > 0 && retryCount <= 6 }
    var hasContent: Bool { !previous.isEmpty }

    init(screenFrame: CGRect, backingScale: CGFloat, renderer: MetalRenderer) {
        self.renderer = renderer
        self.backingScale = backingScale
        self.screenFrame = screenFrame
        slots = (0..<2).map { _ in MetalFrameSlot(device: renderer.device) }
        painter = ScenePainter(frame: screenFrame, backingScale: backingScale)
        super.init(frame: CGRect(origin: .zero, size: screenFrame.size))
        metalLayer.device = renderer.device
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.isOpaque = false
        metalLayer.framebufferOnly = true
        metalLayer.presentsWithTransaction = false
        metalLayer.allowsNextDrawableTimeout = false
        metalLayer.maximumDrawableCount = 2
        metalLayer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metalLayer.contentsScale = backingScale
        metalLayer.frame = bounds
        metalLayer.drawableSize = CGSize(width: (bounds.width * backingScale).rounded(),
                                         height: (bounds.height * backingScale).rounded())
        layer = metalLayer
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    override var isOpaque: Bool { false }

    func present(_ scene: Scene, snow: SnowBank?, ground: GroundLine, snowDirty: Bool) -> Bool {
        let exclusion = scene.beamExclusion?.intersection(screenFrame) ?? .null
        let uniforms = FrameUniforms(
            viewport: SIMD2(Float(screenFrame.width), Float(screenFrame.height)),
            padding: SIMD2(scene.isPixel ? 1.5 : 0, 0),
            exclusion: exclusion.isEmpty ? SIMD4(0, 0, -1, -1) : SIMD4(
                Float(exclusion.minX - screenFrame.minX), Float(exclusion.minY - screenFrame.minY),
                Float(exclusion.maxX - screenFrame.minX), Float(exclusion.maxY - screenFrame.minY)
            )
        )
        if let snow {
            if snowDirty || snowSamples.isEmpty {
                snowSamples.removeAll(keepingCapacity: true)
                for depth in snow.depths { snowSamples.append(Float(depth)) }
                snowRevision += 1
            }
        } else if !snowSamples.isEmpty {
            snowSamples.removeAll(keepingCapacity: true)
            snowRevision += 1
        }
        painter.prepare(scene, tiles: renderer.tiles(for: backingScale, isPixel: scene.isPixel), snow: snow, ground: ground)
        // An untouched layer is already transparent. Once cleared, it has no work to submit.
        if painter.draws.isEmpty && !hasContent {
            retryCount = 0
            return true
        }
        let changed = uniforms != previousUniforms || snowRevision != previousSnowRevision
            || renderer.atlasVersion != previousAtlas || painter.draws != previous
        guard changed || needsFrame else { return retryCount == 0 }

        let slot = slots[nextSlot]
        let gate = slot.available
        guard gate.wait(timeout: .now()) == .success else {
            retryCount = min(retryCount + 1, 7)
            return false
        }
        let batches = painter.draws.batches
        guard let buffers = slot.upload(batches: batches, snow: snowSamples),
              let command = renderer.queue.makeCommandBuffer(), let drawable = metalLayer.nextDrawable() else {
            gate.signal()
            retryCount = min(retryCount + 1, 7)
            return false
        }
        let pass = MTLRenderPassDescriptor()
        let target = pass.colorAttachments[0]!
        target.texture = drawable.texture
        target.clearColor = MTLClearColorMake(0, 0, 0, 0)
        target.loadAction = .clear
        target.storeAction = .store
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else {
            gate.signal()
            retryCount = min(retryCount + 1, 7)
            return false
        }
        var uniformsData = uniforms
        encoder.setVertexBytes(&uniformsData, length: MemoryLayout<FrameUniforms>.stride, index: 1)
        encoder.setFragmentBytes(&uniformsData, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        encoder.setFragmentBuffer(buffers.snow, offset: 0, index: 1)
        encoder.setFragmentTexture(renderer.texture, index: 0)
        // Submit all three layers in one encoder. The front layer adds light, then lays glass over it.
        let spritePipeline = scene.isPixel ? renderer.pixelSprites : renderer.sprites
        let pipelines = [renderer.backShapes, spritePipeline, renderer.additiveShapes, renderer.frontShapes]
        var offset = 0
        for (pipeline, batch) in zip(pipelines, batches) where !batch.isEmpty {
            encoder.setRenderPipelineState(pipeline)
            encoder.setVertexBuffer(buffers.instances, offset: offset, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: batch.count)
            offset += batch.count * MemoryLayout<MetalInstance>.stride
        }
        encoder.endEncoding()
        command.addCompletedHandler { _ in gate.signal() }
        command.present(drawable)
        command.commit()
        nextSlot = (nextSlot + 1) % slots.count
        retryCount = 0
        previousUniforms = uniforms
        previousSnowRevision = snowRevision
        previousAtlas = renderer.atlasVersion
        swap(&painter.draws, &previous)
        return true
    }
}
