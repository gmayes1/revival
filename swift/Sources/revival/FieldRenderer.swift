import Metal
import MetalFX
import simd

struct FrameUniforms {
    var viewProjection: simd_float4x4
    var previousViewProjection: simd_float4x4
    var camera: SIMD4<Float>
    var jitter: SIMD2<Float>
    var rowBase: UInt32
    var rows: UInt32
    var cols: UInt32
    var nowRow: UInt32
    var rowSpacing: Float
    var width: Float
    var heightScale: Float
    var time: Float
    var pastDecay: Float
    var previousPastDecay: Float
    var titleOpacity: Float
    var creditOpacity: Float
    var fade: Float
    var ghostOpacity: Float
    var front: Float
    var previousFront: Float
    var crest: Float
    var previousCrest: Float
    var panelRect: SIMD4<Float>
    var panelOpacity: Float
    var projectionX: Float
    var projectionY: Float
    var peakCrest: Float
    var rippleRadius: Float
    var rippleAmp: Float
    var previousRippleRadius: Float
    var previousRippleAmp: Float
    var pulse: Float
    var hearing: Float
    var explode: Float
    var gainMix: Float
}

func halton(_ index: Int, _ base: Int) -> Float {
    var result: Float = 0
    var f = 1 / Float(base)
    var i = index
    while i > 0 {
        result += f * Float(i % base)
        i /= base
        f /= Float(base)
    }
    return result
}

final class FieldRenderer {
    let renderWidth: Int
    let renderHeight: Int
    let outputWidth: Int
    let outputHeight: Int
    let gridRows: Int
    let nowRow: Int
    let field: SoundField
    let wave: [WaveSample]
    let peakCrest: Float
    let output: any MTLTexture
    let panel: any MTLTexture
    private let device: any MTLDevice
    private let queue: any MTL4CommandQueue
    private let allocator: any MTL4CommandAllocator
    private let commandBuffer: any MTL4CommandBuffer
    private let residency: any MTLResidencySet
    private let fieldPipeline: any MTLRenderPipelineState
    private let ghostPipeline: any MTLRenderPipelineState
    private let sprayPipeline: any MTLRenderPipelineState
    private let sprayTable: any MTL4ArgumentTable
    private let track: any MTLBuffer
    private let reactive: any MTLTexture
    private let sprayCount = 18_000
    private let compositePipeline: any MTLRenderPipelineState
    private let extractPipeline: any MTLComputePipelineState
    private let downPipeline: any MTLComputePipelineState
    private let blurHorizontalPipeline: any MTLComputePipelineState
    private let blurVerticalPipeline: any MTLComputePipelineState
    private let opaqueDepth: any MTLDepthStencilState
    private let ghostDepth: any MTLDepthStencilState
    private let fieldTable: any MTL4ArgumentTable
    private let ghostTable: any MTL4ArgumentTable
    private let compositeTable: any MTL4ArgumentTable
    private let computeTables: [any MTL4ArgumentTable]
    private let uniforms: any MTLBuffer
    private let heights: any MTLBuffer
    private let before: any MTLBuffer
    private let colors: any MTLBuffer
    private let indices: any MTLBuffer
    private let indexCount: Int
    private let color: any MTLTexture
    private let motion: any MTLTexture
    private let depth: any MTLTexture
    private let upscaled: any MTLTexture
    private let bloomNear: any MTLTexture
    private let bloomNearScratch: any MTLTexture
    private let bloomWide: any MTLTexture
    private let bloomWideScratch: any MTLTexture
    private let title: any MTLTexture
    private let credit: any MTLTexture
    private let hearTape: any MTLTexture
    private let hearRestored: any MTLTexture
    let labels: any MTLTexture
    private let layerPipeline: any MTLRenderPipelineState
    private let layerTable: any MTL4ArgumentTable
    private let layers: any MTLBuffer
    private let scaler: any MTL4FXTemporalScaler
    private var previous: CameraState?

    init(
        field: SoundField, wave: [WaveSample], peakCrest: Float, panelWidth: Int, panelHeight: Int, renderWidth: Int,
        renderHeight: Int, outputWidth: Int, outputHeight: Int, aheadRows: Int, behindRows: Int,
        title titleLines: [TextLine], credit creditLines: [TextLine], hearTape: [TextLine], hearRestored: [TextLine]
    ) throws {
        precondition(
            MemoryLayout<FrameUniforms>.stride == 288 && MemoryLayout<FrameUniforms>.offset(of: \.jitter) == 144
                && MemoryLayout<FrameUniforms>.offset(of: \.rowBase) == 152
                && MemoryLayout<FrameUniforms>.offset(of: \.panelRect) == 224)
        guard let device = MTLCreateSystemDefaultDevice() else { throw RenderError.noDevice }
        guard MTLFXTemporalScalerDescriptor.supportsDevice(device) else {
            throw RenderError.setup("MetalFX temporal scaler unsupported")
        }
        self.device = device
        self.field = field
        self.wave = wave
        self.peakCrest = peakCrest
        self.renderWidth = renderWidth
        self.renderHeight = renderHeight
        self.outputWidth = outputWidth
        self.outputHeight = outputHeight
        gridRows = aheadRows + behindRows + 1
        nowRow = behindRows

        guard let queue = device.makeMTL4CommandQueue(), let allocator = device.makeCommandAllocator(),
            let commandBuffer = device.makeCommandBuffer()
        else {
            throw RenderError.setup("queue")
        }
        self.queue = queue
        self.allocator = allocator
        self.commandBuffer = commandBuffer

        let compiler = try device.makeCompiler(descriptor: MTL4CompilerDescriptor())
        let libraryDescriptor = MTL4LibraryDescriptor()
        libraryDescriptor.source = fieldShaderSource
        let library = try compiler.makeLibrary(descriptor: libraryDescriptor)
        func function(_ name: String) -> MTL4LibraryFunctionDescriptor {
            let f = MTL4LibraryFunctionDescriptor()
            f.name = name
            f.library = library
            return f
        }
        func scenePipeline(_ fragment: String, ghost: Bool) throws -> any MTLRenderPipelineState {
            let d = MTL4RenderPipelineDescriptor()
            d.vertexFunctionDescriptor = function("fieldVertex")
            d.fragmentFunctionDescriptor = function(fragment)
            d.colorAttachments[0].pixelFormat = .rgba16Float
            d.colorAttachments[1].pixelFormat = .rg16Float
            d.colorAttachments[2].pixelFormat = .r8Unorm
            d.colorAttachments[2].writeMask = []
            if ghost {
                d.colorAttachments[0].blendingState = .enabled
                d.colorAttachments[0].sourceRGBBlendFactor = .one
                d.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
                d.colorAttachments[0].sourceAlphaBlendFactor = .one
                d.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
                d.colorAttachments[1].writeMask = []
            }
            return try compiler.makeRenderPipelineState(descriptor: d)
        }
        fieldPipeline = try scenePipeline("fieldFragment", ghost: false)
        ghostPipeline = try scenePipeline("ghostFragment", ghost: true)
        let spray = MTL4RenderPipelineDescriptor()
        spray.vertexFunctionDescriptor = function("sprayVertex")
        spray.fragmentFunctionDescriptor = function("sprayFragment")
        spray.colorAttachments[0].pixelFormat = .rgba16Float
        spray.colorAttachments[0].blendingState = .enabled
        spray.colorAttachments[0].sourceRGBBlendFactor = .one
        spray.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        spray.colorAttachments[0].sourceAlphaBlendFactor = .zero
        spray.colorAttachments[0].destinationAlphaBlendFactor = .one
        spray.colorAttachments[1].pixelFormat = .rg16Float
        spray.colorAttachments[2].pixelFormat = .r8Unorm
        spray.colorAttachments[2].blendingState = .enabled
        spray.colorAttachments[2].rgbBlendOperation = .max
        spray.colorAttachments[2].sourceRGBBlendFactor = .one
        spray.colorAttachments[2].destinationRGBBlendFactor = .one
        sprayPipeline = try compiler.makeRenderPipelineState(descriptor: spray)
        let layer = MTL4RenderPipelineDescriptor()
        layer.vertexFunctionDescriptor = function("layerVertex")
        layer.fragmentFunctionDescriptor = function("layerFragment")
        layer.colorAttachments[0].pixelFormat = .rgba16Float
        layer.colorAttachments[0].blendingState = .enabled
        layer.colorAttachments[0].sourceRGBBlendFactor = .one
        layer.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        layer.colorAttachments[0].sourceAlphaBlendFactor = .zero
        layer.colorAttachments[0].destinationAlphaBlendFactor = .one
        layer.colorAttachments[1].pixelFormat = .rg16Float
        layer.colorAttachments[1].writeMask = []
        layer.colorAttachments[2].pixelFormat = .r8Unorm
        layer.colorAttachments[2].blendingState = .enabled
        layer.colorAttachments[2].rgbBlendOperation = .max
        layer.colorAttachments[2].sourceRGBBlendFactor = .one
        layer.colorAttachments[2].destinationRGBBlendFactor = .one
        layerPipeline = try compiler.makeRenderPipelineState(descriptor: layer)
        let composite = MTL4RenderPipelineDescriptor()
        composite.vertexFunctionDescriptor = function("screenVertex")
        composite.fragmentFunctionDescriptor = function("compositeFragment")
        composite.colorAttachments[0].pixelFormat = .bgra8Unorm_srgb
        compositePipeline = try compiler.makeRenderPipelineState(descriptor: composite)
        func kernel(_ name: String) throws -> any MTLComputePipelineState {
            let d = MTL4ComputePipelineDescriptor()
            d.computeFunctionDescriptor = function(name)
            return try compiler.makeComputePipelineState(descriptor: d)
        }
        extractPipeline = try kernel("bloomExtract")
        downPipeline = try kernel("bloomDown")
        blurHorizontalPipeline = try kernel("blurHorizontal")
        blurVerticalPipeline = try kernel("blurVertical")

        let opaque = MTLDepthStencilDescriptor()
        opaque.depthCompareFunction = .less
        opaque.isDepthWriteEnabled = true
        let translucent = MTLDepthStencilDescriptor()
        translucent.depthCompareFunction = .lessEqual
        translucent.isDepthWriteEnabled = false
        guard let opaqueDepth = device.makeDepthStencilState(descriptor: opaque),
            let ghostDepth = device.makeDepthStencilState(descriptor: translucent)
        else {
            throw RenderError.setup("depth state")
        }
        self.opaqueDepth = opaqueDepth
        self.ghostDepth = ghostDepth

        func table(buffers: Int, textures: Int) throws -> any MTL4ArgumentTable {
            let d = MTL4ArgumentTableDescriptor()
            d.maxBufferBindCount = buffers
            d.maxTextureBindCount = textures
            d.initializeBindings = true
            return try device.makeArgumentTable(descriptor: d)
        }
        fieldTable = try table(buffers: 4, textures: 0)
        ghostTable = try table(buffers: 4, textures: 0)
        sprayTable = try table(buffers: 4, textures: 0)
        layerTable = try table(buffers: 2, textures: 0)
        compositeTable = try table(buffers: 1, textures: 9)
        computeTables = try (0..<6).map { _ in try table(buffers: 0, textures: 2) }

        func buffer<T>(_ array: [T]) throws -> any MTLBuffer {
            guard
                let b = array.withUnsafeBytes({
                    device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)
                })
            else {
                throw RenderError.setup("buffer")
            }
            return b
        }
        guard let uniforms = device.makeBuffer(length: MemoryLayout<FrameUniforms>.stride, options: .storageModeShared)
        else { throw RenderError.setup("uniforms") }
        self.uniforms = uniforms
        heights = try buffer(field.heights)
        before = try buffer(field.before)
        colors = try buffer(field.colors)
        layers = try buffer(field.layers)
        track = try buffer(wave.map { SIMD2($0.front, $0.crest) } + [SIMD2(wave.last!.front, 0)])
        let cols = (field.bands - 1) * columnSteps + 1
        let vertexRows = (gridRows - 1) * rowSteps + 1
        var indexData = [UInt32]()
        indexData.reserveCapacity((vertexRows - 1) * (cols - 1) * 6)
        for r in 0..<(vertexRows - 1) {
            for c in 0..<(cols - 1) {
                let a = UInt32(r * cols + c)
                let b = a + 1
                let d = a + UInt32(cols)
                let e = d + 1
                indexData.append(contentsOf: [a, d, b, b, d, e])
            }
        }
        indexCount = indexData.count
        indices = try buffer(indexData)

        let scalerDescriptor = MTLFXTemporalScalerDescriptor()
        scalerDescriptor.inputWidth = renderWidth
        scalerDescriptor.inputHeight = renderHeight
        scalerDescriptor.outputWidth = outputWidth
        scalerDescriptor.outputHeight = outputHeight
        scalerDescriptor.colorTextureFormat = .rgba16Float
        scalerDescriptor.depthTextureFormat = .depth32Float
        scalerDescriptor.motionTextureFormat = .rg16Float
        scalerDescriptor.outputTextureFormat = .rgba16Float
        scalerDescriptor.requiresSynchronousInitialization = true
        scalerDescriptor.isReactiveMaskTextureEnabled = true
        scalerDescriptor.reactiveMaskTextureFormat = .r8Unorm
        guard let scaler = scalerDescriptor.makeTemporalScaler(device: device, compiler: compiler) else {
            throw RenderError.setup("temporal scaler")
        }
        scaler.motionVectorScaleX = Float(renderWidth)
        scaler.motionVectorScaleY = Float(renderHeight)
        scaler.inputContentWidth = renderWidth
        scaler.inputContentHeight = renderHeight
        scaler.isDepthReversed = false
        self.scaler = scaler

        func texture(
            _ format: MTLPixelFormat, _ width: Int, _ height: Int, _ usage: MTLTextureUsage, shared: Bool = false
        ) throws -> any MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: format, width: width, height: height, mipmapped: false)
            d.usage = usage
            d.storageMode = shared ? .shared : .private
            guard let t = device.makeTexture(descriptor: d) else {
                throw RenderError.setup("texture \(format.rawValue)")
            }
            return t
        }
        color = try texture(
            .rgba16Float, renderWidth, renderHeight, scaler.colorTextureUsage.union([.renderTarget, .shaderRead]))
        motion = try texture(
            .rg16Float, renderWidth, renderHeight, scaler.motionTextureUsage.union([.renderTarget, .shaderRead]))
        reactive = try texture(
            .r8Unorm, renderWidth, renderHeight, scaler.reactiveMaskTextureUsage.union([.renderTarget, .shaderRead]))
        depth = try texture(
            .depth32Float, renderWidth, renderHeight, scaler.depthTextureUsage.union([.renderTarget, .shaderRead]))
        upscaled = try texture(
            .rgba16Float, outputWidth, outputHeight,
            scaler.outputTextureUsage.union([.renderTarget, .shaderRead, .shaderWrite]))
        let nearWidth = outputWidth / 4
        let nearHeight = outputHeight / 4
        bloomNear = try texture(.rgba16Float, nearWidth, nearHeight, [.shaderRead, .shaderWrite])
        bloomNearScratch = try texture(.rgba16Float, nearWidth, nearHeight, [.shaderRead, .shaderWrite])
        bloomWide = try texture(.rgba16Float, nearWidth / 4, nearHeight / 4, [.shaderRead, .shaderWrite])
        bloomWideScratch = try texture(.rgba16Float, nearWidth / 4, nearHeight / 4, [.shaderRead, .shaderWrite])
        output = try texture(.bgra8Unorm_srgb, outputWidth, outputHeight, [.renderTarget, .shaderRead], shared: true)
        title = try textTexture(device: device, width: outputWidth, height: outputHeight, lines: titleLines)
        credit = try textTexture(device: device, width: outputWidth, height: outputHeight, lines: creditLines)
        self.hearTape = try textTexture(device: device, width: outputWidth, height: outputHeight, lines: hearTape)
        self.hearRestored = try textTexture(
            device: device, width: outputWidth, height: outputHeight, lines: hearRestored)
        labels = try textTexture(device: device, width: outputWidth, height: outputHeight, lines: [])
        panel = try texture(.rgba8Unorm_srgb, panelWidth, panelHeight, [.shaderRead], shared: true)

        fieldTable.setAddress(uniforms.gpuAddress, index: 0)
        fieldTable.setAddress(heights.gpuAddress, index: 1)
        fieldTable.setAddress(colors.gpuAddress, index: 2)
        fieldTable.setAddress(before.gpuAddress, index: 3)
        ghostTable.setAddress(uniforms.gpuAddress, index: 0)
        ghostTable.setAddress(before.gpuAddress, index: 1)
        ghostTable.setAddress(colors.gpuAddress, index: 2)
        ghostTable.setAddress(before.gpuAddress, index: 3)
        sprayTable.setAddress(uniforms.gpuAddress, index: 0)
        sprayTable.setAddress(heights.gpuAddress, index: 1)
        sprayTable.setAddress(before.gpuAddress, index: 2)
        sprayTable.setAddress(track.gpuAddress, index: 3)
        compositeTable.setAddress(uniforms.gpuAddress, index: 0)
        layerTable.setAddress(uniforms.gpuAddress, index: 0)
        layerTable.setAddress(layers.gpuAddress, index: 1)
        for (index, t) in [
            upscaled, bloomNear, bloomWide, title, credit, panel, self.hearTape, self.hearRestored, labels,
        ].enumerated() {
            compositeTable.setTexture(t.gpuResourceID, index: index)
        }
        let chain: [(any MTLTexture, any MTLTexture)] = [
            (upscaled, bloomNear), (bloomNear, bloomNearScratch), (bloomNearScratch, bloomNear),
            (bloomNear, bloomWide), (bloomWide, bloomWideScratch), (bloomWideScratch, bloomWide),
        ]
        for (table, pair) in zip(computeTables, chain) {
            table.setTexture(pair.0.gpuResourceID, index: 0)
            table.setTexture(pair.1.gpuResourceID, index: 1)
        }

        let residencyDescriptor = MTLResidencySetDescriptor()
        residencyDescriptor.initialCapacity = 24
        residency = try device.makeResidencySet(descriptor: residencyDescriptor)
        let allocations: [any MTLAllocation] = [
            uniforms, heights, before, colors, indices, track, color, motion, reactive, depth, upscaled, bloomNear,
            bloomNearScratch, bloomWide, bloomWideScratch, output, title, credit, panel, self.hearTape,
            self.hearRestored, labels, layers,
        ]
        for allocation in allocations {
            residency.addAllocation(allocation)
        }
        residency.commit()
        residency.requestResidency()
        queue.addResidencySet(residency)
    }

    deinit {
        queue.removeResidencySet(residency)
    }

    private func projection(_ state: CameraState) -> simd_float4x4 {
        perspective(fovY: state.fov * .pi / 180, aspect: Float(renderWidth) / Float(renderHeight), near: 0.02, far: 40)
    }

    func viewProjection(_ state: CameraState) -> simd_float4x4 {
        cameraViewProjection(state, aspect: Float(renderWidth) / Float(renderHeight))
    }

    func render(
        frame: Int, state: CameraState, totalFrames: Int, panelRect: SIMD4<Float> = .zero, panelOpacity: Float = 0,
        hearing: Float = 1, explode: Float = 0, gainMix: Float = 0,
        beat: BeatState = BeatState(rippleRadius: 0, rippleAmp: 0, pulse: 0),
        previousBeat: BeatState = BeatState(rippleRadius: 0, rippleAmp: 0, pulse: 0)
    ) async throws {
        let t = Float(frame) / Float(field.fps)
        let total = Float(totalFrames) / Float(field.fps)
        let reset = previous == nil
        let last = previous ?? state
        previous = state
        let phase = frame % 32 + 1
        let jitterPixels = SIMD2(halton(phase, 2) - 0.5, halton(phase, 3) - 0.5)
        func ramp(_ x: Float, _ a: Float, _ b: Float) -> Float { min(1, max(0, (x - a) / (b - a))) }
        var values = FrameUniforms(
            viewProjection: viewProjection(state),
            previousViewProjection: viewProjection(last),
            camera: SIMD4(state.eye, 1),
            jitter: SIMD2(2 * jitterPixels.x / Float(renderWidth), -2 * jitterPixels.y / Float(renderHeight)),
            rowBase: UInt32(frame), rows: UInt32(field.rows), cols: UInt32(field.bands), nowRow: UInt32(nowRow),
            rowSpacing: 0.022, width: 3.6, heightScale: 0.55, time: t,
            pastDecay: state.pastDecay, previousPastDecay: last.pastDecay,
            titleOpacity: ramp(t, 0.8, 2.0) * (1 - ramp(t, 7.5, 9.0)),
            creditOpacity: 0.85 * ramp(t, 9.0, 10.5),
            fade: ramp(t, 0, 1) * (1 - ramp(t, total - 3, total)),
            ghostOpacity: 1,
            front: wave[frame + 1].front, previousFront: wave[frame].front,
            crest: wave[frame + 1].crest, previousCrest: wave[frame].crest,
            panelRect: panelRect, panelOpacity: panelOpacity,
            projectionX: projection(state).columns.0.x, projectionY: projection(state).columns.1.y,
            peakCrest: peakCrest,
            rippleRadius: beat.rippleRadius, rippleAmp: beat.rippleAmp,
            previousRippleRadius: previousBeat.rippleRadius, previousRippleAmp: previousBeat.rippleAmp,
            pulse: beat.pulse, hearing: hearing, explode: explode, gainMix: gainMix)
        uniforms.contents().copyMemory(from: &values, byteCount: MemoryLayout<FrameUniforms>.stride)

        allocator.reset()
        commandBuffer.beginCommandBuffer(allocator: allocator)

        let scenePass = MTL4RenderPassDescriptor()
        scenePass.colorAttachments[0].texture = color
        scenePass.colorAttachments[0].loadAction = .clear
        scenePass.colorAttachments[0].clearColor = MTLClearColor(red: 0.004, green: 0.005, blue: 0.009, alpha: 1)
        scenePass.colorAttachments[0].storeAction = .store
        scenePass.colorAttachments[1].texture = motion
        scenePass.colorAttachments[1].loadAction = .clear
        scenePass.colorAttachments[1].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        scenePass.colorAttachments[1].storeAction = .store
        scenePass.colorAttachments[2].texture = reactive
        scenePass.colorAttachments[2].loadAction = .clear
        scenePass.colorAttachments[2].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        scenePass.colorAttachments[2].storeAction = .store
        scenePass.depthAttachment.texture = depth
        scenePass.depthAttachment.loadAction = .clear
        scenePass.depthAttachment.clearDepth = 1
        scenePass.depthAttachment.storeAction = .store
        guard let scene = commandBuffer.makeRenderCommandEncoder(descriptor: scenePass) else {
            throw RenderError.setup("scene encoder")
        }
        scene.setCullMode(.none)
        scene.setRenderPipelineState(fieldPipeline)
        scene.setDepthStencilState(opaqueDepth)
        scene.setArgumentTable(fieldTable, stages: [.vertex, .fragment])
        scene.drawIndexedPrimitives(
            primitiveType: .triangle, indexCount: indexCount, indexType: .uint32, indexBuffer: indices.gpuAddress,
            indexBufferLength: indices.length)
        scene.setRenderPipelineState(ghostPipeline)
        scene.setDepthStencilState(ghostDepth)
        scene.setArgumentTable(ghostTable, stages: [.vertex, .fragment])
        scene.drawIndexedPrimitives(
            primitiveType: .triangle, indexCount: indexCount, indexType: .uint32, indexBuffer: indices.gpuAddress,
            indexBufferLength: indices.length)
        if explode > 0 {
            scene.setRenderPipelineState(layerPipeline)
            scene.setArgumentTable(layerTable, stages: [.vertex, .fragment])
            scene.drawIndexedPrimitives(
                primitiveType: .triangle, indexCount: indexCount, indexType: .uint32, indexBuffer: indices.gpuAddress,
                indexBufferLength: indices.length, instanceCount: stemPalette.count)
        }
        scene.setRenderPipelineState(sprayPipeline)
        scene.setArgumentTable(sprayTable, stages: [.vertex, .fragment])
        scene.drawPrimitives(primitiveType: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: sprayCount)
        scene.barrier(afterStages: .fragment, beforeQueueStages: .all, visibilityOptions: .device)
        scene.endEncoding()

        scaler.colorTexture = color
        scaler.depthTexture = depth
        scaler.motionTexture = motion
        scaler.reactiveMaskTexture = reactive
        scaler.outputTexture = upscaled
        scaler.jitterOffsetX = jitterPixels.x
        scaler.jitterOffsetY = jitterPixels.y
        scaler.reset = reset
        scaler.encode(commandBuffer: commandBuffer)

        guard let bloom = commandBuffer.makeComputeCommandEncoder() else { throw RenderError.setup("compute encoder") }
        bloom.barrier(afterQueueStages: .all, beforeStages: .dispatch, visibilityOptions: .device)
        let steps: [(any MTLComputePipelineState, any MTLTexture)] = [
            (extractPipeline, bloomNear), (blurHorizontalPipeline, bloomNearScratch), (blurVerticalPipeline, bloomNear),
            (downPipeline, bloomWide), (blurHorizontalPipeline, bloomWideScratch), (blurVerticalPipeline, bloomWide),
        ]
        for (index, step) in steps.enumerated() {
            bloom.setComputePipelineState(step.0)
            bloom.setArgumentTable(computeTables[index])
            bloom.dispatchThreads(
                threadsPerGrid: MTLSize(width: step.1.width, height: step.1.height, depth: 1),
                threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            bloom.barrier(afterEncoderStages: .dispatch, beforeEncoderStages: .dispatch, visibilityOptions: .device)
        }
        bloom.barrier(afterStages: .dispatch, beforeQueueStages: .fragment, visibilityOptions: .device)
        bloom.endEncoding()

        let finalPass = MTL4RenderPassDescriptor()
        finalPass.colorAttachments[0].texture = output
        finalPass.colorAttachments[0].loadAction = .dontCare
        finalPass.colorAttachments[0].storeAction = .store
        guard let final = commandBuffer.makeRenderCommandEncoder(descriptor: finalPass) else {
            throw RenderError.setup("composite encoder")
        }
        final.barrier(afterQueueStages: [.dispatch, .fragment], beforeStages: .fragment, visibilityOptions: .device)
        final.setRenderPipelineState(compositePipeline)
        final.setArgumentTable(compositeTable, stages: [.fragment])
        final.drawPrimitives(primitiveType: .triangle, vertexStart: 0, vertexCount: 3)
        final.endEncoding()
        commandBuffer.endCommandBuffer()
        try await submit()
    }

    private func submit() async throws {
        let buffer = commandBuffer
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            let options = MTL4CommitOptions()
            options.addFeedbackHandler { feedback in
                if let error = feedback.error {
                    continuation.resume(throwing: RenderError.gpu(error.localizedDescription))
                } else {
                    continuation.resume()
                }
            }
            queue.commit([buffer], options: options)
        }
    }
}
