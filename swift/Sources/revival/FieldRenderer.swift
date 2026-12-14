import Metal
import simd

struct FrameUniforms {
    var viewProjection: simd_float4x4
    var camera: SIMD4<Float>
    var jitter: SIMD2<Float>
    var rowBase: Int32
    var rows: UInt32
    var cols: UInt32
    var nowRow: Float
    var rowSpacing: Float
    var width: Float
    var heightScale: Float
    var time: Float
    var pastDecay: Float
    var titleOpacity: Float
    var creditOpacity: Float
    var fade: Float
    var ghostOpacity: Float
    var front: Float
    var crest: Float
    var panelRect: SIMD4<Float>
    var panelOpacity: Float
    var projectionX: Float
    var projectionY: Float
    var peakCrest: Float
    var rippleRadius: Float
    var rippleAmp: Float
    var pulse: Float
    var hearing: Float
    var explode: Float
    var gainMix: Float
    var rowUnit: Float
    var clock60: Float
    var subframes: Float
}

struct SceneMoment {
    var time: Double
    var camera: CameraState
    var front: Float
    var crest: Float
    var beat: BeatState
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
    let width: Int
    let height: Int
    let gridRows: Int
    let nowRow: Int
    let rowsPerSecond: Double
    let subframes: Int
    let shutter: Double
    let field: SoundField
    let peakCrest: Float
    let output: any MTLTexture
    let panel: any MTLTexture
    let labels: any MTLTexture
    private let device: any MTLDevice
    private let queue: any MTL4CommandQueue
    private let allocator: any MTL4CommandAllocator
    private let commandBuffer: any MTL4CommandBuffer
    private let residency: any MTLResidencySet
    private let fieldPipeline: any MTLRenderPipelineState
    private let ghostPipeline: any MTLRenderPipelineState
    private let sprayPipeline: any MTLRenderPipelineState
    private let layerPipeline: any MTLRenderPipelineState
    private let compositePipeline: any MTLRenderPipelineState
    private let accumulateFirstPipeline: any MTLComputePipelineState
    private let accumulatePipeline: any MTLComputePipelineState
    private let resolvePipeline: any MTLComputePipelineState
    private let extractPipeline: any MTLComputePipelineState
    private let downPipeline: any MTLComputePipelineState
    private let blurHorizontalPipeline: any MTLComputePipelineState
    private let blurVerticalPipeline: any MTLComputePipelineState
    private let opaqueDepth: any MTLDepthStencilState
    private let ghostDepth: any MTLDepthStencilState
    private let fieldTable: any MTL4ArgumentTable
    private let ghostTable: any MTL4ArgumentTable
    private let sprayTable: any MTL4ArgumentTable
    private let layerTable: any MTL4ArgumentTable
    private let compositeTable: any MTL4ArgumentTable
    private let accumulateTable: any MTL4ArgumentTable
    private let resolveTable: any MTL4ArgumentTable
    private let computeTables: [any MTL4ArgumentTable]
    private let sprayCount = 18_000
    private let uniforms: any MTLBuffer
    private let heights: any MTLBuffer
    private let before: any MTLBuffer
    private let colors: any MTLBuffer
    private let layers: any MTLBuffer
    private let track: any MTLBuffer
    private let indices: any MTLBuffer
    private let indexCount: Int
    private let color: any MTLTexture
    private let depth: any MTLTexture
    private let accumulation: any MTLTexture
    private let resolved: any MTLTexture
    private let bloomNear: any MTLTexture
    private let bloomNearScratch: any MTLTexture
    private let bloomWide: any MTLTexture
    private let bloomWideScratch: any MTLTexture
    private let title: any MTLTexture
    private let credit: any MTLTexture
    private let hearTape: any MTLTexture
    private let hearRestored: any MTLTexture

    init(
        field: SoundField, wave: [WaveSample], peakCrest: Float, panelWidth: Int, panelHeight: Int, width: Int,
        height: Int, aheadRows: Int, behindRows: Int, subframes: Int, shutter: Double,
        title titleLines: [TextLine], credit creditLines: [TextLine], hearTape: [TextLine], hearRestored: [TextLine]
    ) throws {
        precondition(
            MemoryLayout<FrameUniforms>.stride == 240 && MemoryLayout<FrameUniforms>.offset(of: \.jitter) == 80
                && MemoryLayout<FrameUniforms>.offset(of: \.rowBase) == 88
                && MemoryLayout<FrameUniforms>.offset(of: \.panelRect) == 160
                && MemoryLayout<FrameUniforms>.offset(of: \.subframes) == 224)
        guard let device = MTLCreateSystemDefaultDevice() else { throw RenderError.noDevice }
        self.device = device
        self.field = field
        self.peakCrest = peakCrest
        self.width = width
        self.height = height
        self.subframes = subframes
        self.shutter = shutter
        rowsPerSecond = field.fps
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
        func premultiplied(_ d: MTL4RenderPipelineDescriptor) {
            d.colorAttachments[0].blendingState = .enabled
            d.colorAttachments[0].sourceRGBBlendFactor = .one
            d.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
            d.colorAttachments[0].sourceAlphaBlendFactor = .zero
            d.colorAttachments[0].destinationAlphaBlendFactor = .one
        }
        func scenePipeline(_ vertex: String, _ fragment: String, blended: Bool) throws -> any MTLRenderPipelineState {
            let d = MTL4RenderPipelineDescriptor()
            d.vertexFunctionDescriptor = function(vertex)
            d.fragmentFunctionDescriptor = function(fragment)
            d.colorAttachments[0].pixelFormat = .rgba16Float
            if blended { premultiplied(d) }
            return try compiler.makeRenderPipelineState(descriptor: d)
        }
        fieldPipeline = try scenePipeline("fieldVertex", "fieldFragment", blended: false)
        ghostPipeline = try scenePipeline("fieldVertex", "ghostFragment", blended: true)
        sprayPipeline = try scenePipeline("sprayVertex", "sprayFragment", blended: true)
        layerPipeline = try scenePipeline("layerVertex", "layerFragment", blended: true)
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
        accumulateFirstPipeline = try kernel("accumulateFirst")
        accumulatePipeline = try kernel("accumulate")
        resolvePipeline = try kernel("resolve")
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
        accumulateTable = try table(buffers: 0, textures: 2)
        resolveTable = try table(buffers: 1, textures: 2)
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
        color = try texture(.rgba16Float, width, height, [.renderTarget, .shaderRead])
        depth = try texture(.depth32Float, width, height, [.renderTarget])
        accumulation = try texture(.rgba32Float, width, height, [.shaderRead, .shaderWrite])
        resolved = try texture(.rgba16Float, width, height, [.shaderRead, .shaderWrite])
        let nearWidth = width / 4
        let nearHeight = height / 4
        bloomNear = try texture(.rgba16Float, nearWidth, nearHeight, [.shaderRead, .shaderWrite])
        bloomNearScratch = try texture(.rgba16Float, nearWidth, nearHeight, [.shaderRead, .shaderWrite])
        bloomWide = try texture(.rgba16Float, nearWidth / 4, nearHeight / 4, [.shaderRead, .shaderWrite])
        bloomWideScratch = try texture(.rgba16Float, nearWidth / 4, nearHeight / 4, [.shaderRead, .shaderWrite])
        output = try texture(.bgra8Unorm_srgb, width, height, [.renderTarget, .shaderRead], shared: true)
        title = try textTexture(device: device, width: width, height: height, lines: titleLines)
        credit = try textTexture(device: device, width: width, height: height, lines: creditLines)
        self.hearTape = try textTexture(device: device, width: width, height: height, lines: hearTape)
        self.hearRestored = try textTexture(device: device, width: width, height: height, lines: hearRestored)
        labels = try textTexture(device: device, width: width, height: height, lines: [])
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
        accumulateTable.setTexture(color.gpuResourceID, index: 0)
        accumulateTable.setTexture(accumulation.gpuResourceID, index: 1)
        resolveTable.setAddress(uniforms.gpuAddress, index: 0)
        resolveTable.setTexture(accumulation.gpuResourceID, index: 0)
        resolveTable.setTexture(resolved.gpuResourceID, index: 1)
        for (index, t) in [
            resolved, bloomNear, bloomWide, title, credit, panel, self.hearTape, self.hearRestored, labels,
        ].enumerated() {
            compositeTable.setTexture(t.gpuResourceID, index: index)
        }
        let chain: [(any MTLTexture, any MTLTexture)] = [
            (resolved, bloomNear), (bloomNear, bloomNearScratch), (bloomNearScratch, bloomNear),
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
            uniforms, heights, before, colors, indices, track, color, depth, accumulation, resolved, bloomNear,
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
        perspective(fovY: state.fov * .pi / 180, aspect: Float(width) / Float(height), near: 0.02, far: 40)
    }

    func viewProjection(_ state: CameraState) -> simd_float4x4 {
        cameraViewProjection(state, aspect: Float(width) / Float(height))
    }

    func momentTimes(frame: Int, fps: Double) -> [Double] {
        (0..<subframes).map { s in
            (Double(frame) + (Double(s) + 0.5) / Double(subframes) * shutter - shutter / 2) / fps
        }
    }

    private func values(
        _ m: SceneMoment, jitter: SIMD2<Float>, total: Float, panelRect: SIMD4<Float>, panelOpacity: Float
    ) -> FrameUniforms {
        let t = Float(m.time)
        let position = m.time * rowsPerSecond
        let base = position.rounded(.down)
        func ramp(_ x: Float, _ a: Float, _ b: Float) -> Float { min(1, max(0, (x - a) / (b - a))) }
        let p = projection(m.camera)
        return FrameUniforms(
            viewProjection: viewProjection(m.camera), camera: SIMD4(m.camera.eye, 1), jitter: jitter,
            rowBase: Int32(base), rows: UInt32(field.rows), cols: UInt32(field.bands),
            nowRow: Float(nowRow) + Float(position - base), rowSpacing: Float(0.022 * 60 / rowsPerSecond), width: 3.6,
            heightScale: 0.55, time: t, pastDecay: m.camera.pastDecay,
            titleOpacity: ramp(t, 0.8, 2.0) * (1 - ramp(t, 7.5, 9.0)), creditOpacity: 0.85 * ramp(t, 9.0, 10.5),
            fade: ramp(t, 0, 1) * (1 - ramp(t, total - 3, total)), ghostOpacity: 1, front: m.front, crest: m.crest,
            panelRect: panelRect, panelOpacity: panelOpacity, projectionX: p.columns.0.x, projectionY: p.columns.1.y,
            peakCrest: peakCrest, rippleRadius: m.beat.rippleRadius, rippleAmp: m.beat.rippleAmp, pulse: m.beat.pulse,
            hearing: m.hearing, explode: m.explode, gainMix: m.gainMix, rowUnit: Float(60 / rowsPerSecond),
            clock60: t * 60, subframes: Float(subframes))
    }

    private func write(_ v: FrameUniforms) {
        var v = v
        uniforms.contents().copyMemory(from: &v, byteCount: MemoryLayout<FrameUniforms>.stride)
    }

    private func dispatch(
        _ encoder: any MTL4ComputeCommandEncoder, _ pipeline: any MTLComputePipelineState,
        _ table: any MTL4ArgumentTable, _ target: any MTLTexture
    ) {
        encoder.setComputePipelineState(pipeline)
        encoder.setArgumentTable(table)
        encoder.dispatchThreads(
            threadsPerGrid: MTLSize(width: target.width, height: target.height, depth: 1),
            threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
    }

    func render(
        moments: [SceneMoment], frameTime: Double, totalSeconds: Double, panelRect: SIMD4<Float> = .zero,
        panelOpacity: Float = 0
    ) async throws {
        precondition(moments.count == subframes)
        let total = Float(totalSeconds)
        for (s, moment) in moments.enumerated() {
            let phase = s % 64 + 1
            let pixels = SIMD2(halton(phase, 2) - 0.5, halton(phase, 3) - 0.5)
            let jitter = SIMD2(2 * pixels.x / Float(width), -2 * pixels.y / Float(height))
            write(values(moment, jitter: jitter, total: total, panelRect: panelRect, panelOpacity: panelOpacity))
            allocator.reset()
            commandBuffer.beginCommandBuffer(allocator: allocator)
            let scenePass = MTL4RenderPassDescriptor()
            scenePass.colorAttachments[0].texture = color
            scenePass.colorAttachments[0].loadAction = .clear
            scenePass.colorAttachments[0].clearColor = MTLClearColor(red: 0.004, green: 0.005, blue: 0.009, alpha: 1)
            scenePass.colorAttachments[0].storeAction = .store
            scenePass.depthAttachment.texture = depth
            scenePass.depthAttachment.loadAction = .clear
            scenePass.depthAttachment.clearDepth = 1
            scenePass.depthAttachment.storeAction = .dontCare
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
            if moment.explode > 0 {
                scene.setRenderPipelineState(layerPipeline)
                scene.setArgumentTable(layerTable, stages: [.vertex, .fragment])
                scene.drawIndexedPrimitives(
                    primitiveType: .triangle, indexCount: indexCount, indexType: .uint32,
                    indexBuffer: indices.gpuAddress, indexBufferLength: indices.length,
                    instanceCount: stemPalette.count)
            }
            scene.setRenderPipelineState(sprayPipeline)
            scene.setArgumentTable(sprayTable, stages: [.vertex, .fragment])
            scene.drawPrimitives(primitiveType: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: sprayCount)
            scene.barrier(afterStages: .fragment, beforeQueueStages: .dispatch, visibilityOptions: .device)
            scene.endEncoding()
            guard let accumulate = commandBuffer.makeComputeCommandEncoder() else {
                throw RenderError.setup("accumulate encoder")
            }
            accumulate.barrier(afterQueueStages: .fragment, beforeStages: .dispatch, visibilityOptions: .device)
            dispatch(accumulate, s == 0 ? accumulateFirstPipeline : accumulatePipeline, accumulateTable, accumulation)
            accumulate.endEncoding()
            commandBuffer.endCommandBuffer()
            try await submit()
        }

        let middle = moments[moments.count / 2]
        var final = values(middle, jitter: .zero, total: total, panelRect: panelRect, panelOpacity: panelOpacity)
        final.time = Float(frameTime)
        final.pulse = moments.map(\.beat.pulse).reduce(0, +) / Float(moments.count)
        final.hearing = moments.map(\.hearing).reduce(0, +) / Float(moments.count)
        final.fade = {
            let t = Float(frameTime)
            func ramp(_ x: Float, _ a: Float, _ b: Float) -> Float { min(1, max(0, (x - a) / (b - a))) }
            return ramp(t, 0, 1) * (1 - ramp(t, total - 3, total))
        }()
        write(final)
        allocator.reset()
        commandBuffer.beginCommandBuffer(allocator: allocator)
        guard let post = commandBuffer.makeComputeCommandEncoder() else { throw RenderError.setup("compute encoder") }
        dispatch(post, resolvePipeline, resolveTable, resolved)
        post.barrier(afterEncoderStages: .dispatch, beforeEncoderStages: .dispatch, visibilityOptions: .device)
        let steps: [(any MTLComputePipelineState, any MTLTexture)] = [
            (extractPipeline, bloomNear), (blurHorizontalPipeline, bloomNearScratch), (blurVerticalPipeline, bloomNear),
            (downPipeline, bloomWide), (blurHorizontalPipeline, bloomWideScratch), (blurVerticalPipeline, bloomWide),
        ]
        for (index, step) in steps.enumerated() {
            dispatch(post, step.0, computeTables[index], step.1)
            post.barrier(afterEncoderStages: .dispatch, beforeEncoderStages: .dispatch, visibilityOptions: .device)
        }
        post.barrier(afterStages: .dispatch, beforeQueueStages: .fragment, visibilityOptions: .device)
        post.endEncoding()

        let finalPass = MTL4RenderPassDescriptor()
        finalPass.colorAttachments[0].texture = output
        finalPass.colorAttachments[0].loadAction = .dontCare
        finalPass.colorAttachments[0].storeAction = .store
        guard let composite = commandBuffer.makeRenderCommandEncoder(descriptor: finalPass) else {
            throw RenderError.setup("composite encoder")
        }
        composite.barrier(afterQueueStages: .dispatch, beforeStages: .fragment, visibilityOptions: .device)
        composite.setRenderPipelineState(compositePipeline)
        composite.setArgumentTable(compositeTable, stages: [.fragment])
        composite.drawPrimitives(primitiveType: .triangle, vertexStart: 0, vertexCount: 3)
        composite.endEncoding()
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
