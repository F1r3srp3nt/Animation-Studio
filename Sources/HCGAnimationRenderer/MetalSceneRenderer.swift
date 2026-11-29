import Foundation
import HCGAnimationCore
import Metal
import MetalKit
import QuartzCore
import simd

// GPU-side layouts. These must match the structs in ShaderSource.metal exactly.

struct GPULight {
    var positionOrDirection: SIMD4<Float>
    var colorIntensity: SIMD4<Float>
    var params: SIMD4<Float>

    static let zero = GPULight(positionOrDirection: .zero, colorIntensity: .zero, params: .zero)
}

struct GPUFrameUniforms {
    var viewProjection: simd_float4x4
    var cameraPosition: SIMD4<Float>
    var ambient: SIMD4<Float>
    var lightCount: SIMD4<Int32>
    var lights: (GPULight, GPULight, GPULight, GPULight)
}

struct GPUObjectUniforms {
    var model: simd_float4x4
    var normalMatrix: simd_float4x4
    var baseColor: SIMD4<Float>
    var emissive: SIMD4<Float>
    var material: SIMD4<Float>
}

extension Mat4 {
    var float4x4Value: simd_float4x4 {
        let f = floats
        return simd_float4x4(
            SIMD4<Float>(f[0], f[1], f[2], f[3]),
            SIMD4<Float>(f[4], f[5], f[6], f[7]),
            SIMD4<Float>(f[8], f[9], f[10], f[11]),
            SIMD4<Float>(f[12], f[13], f[14], f[15])
        )
    }
}

extension ColorRGBA {
    /// Linear-light RGBA for the GPU (the drawable is sRGB, so output is encoded by the hardware).
    var linearSIMD: SIMD4<Float> {
        let l = linear
        return SIMD4<Float>(Float(l.r), Float(l.g), Float(l.b), Float(l.a))
    }
}

extension Vec3 {
    func simd4(_ w: Float) -> SIMD4<Float> { SIMD4<Float>(Float(x), Float(y), Float(z), w) }
}

public enum RendererError: Error, LocalizedError {
    case metalUnavailable
    case pipeline(String)

    public var errorDescription: String? {
        switch self {
        case .metalUnavailable: return "Metal is not available on this Mac, so the 3D view cannot be shown."
        case .pipeline(let d): return "The 3D renderer could not start: \(d)"
        }
    }
}

/// Draws `RenderFrame`s with Metal. Shared by the editor viewport, the sample player and any
/// HCG app that embeds `AnimationPlayerView`.
public final class MetalSceneRenderer: NSObject, MTKViewDelegate {
    public let device: MTLDevice
    private let queue: MTLCommandQueue
    private let litPipeline: MTLRenderPipelineState
    private let linePipeline: MTLRenderPipelineState
    private let depthState: MTLDepthStencilState
    private let lineDepthState: MTLDepthStencilState
    private var meshes: [MeshKind: (vertices: MTLBuffer, indices: MTLBuffer, count: Int)] = [:]
    private var lastTimestamp: CFTimeInterval?

    /// Supplies the frame to draw for a drawable of the given size in points.
    public var frameProvider: ((CGSize) -> RenderFrame?)?
    /// Called once per display refresh, before drawing, with the elapsed time in seconds.
    public var onTick: ((Double) -> Void)?

    public static let colorPixelFormat: MTLPixelFormat = .bgra8Unorm_srgb
    public static let depthPixelFormat: MTLPixelFormat = .depth32Float

    public init(device: MTLDevice, sampleCount: Int) throws {
        self.device = device
        guard let queue = device.makeCommandQueue() else { throw RendererError.metalUnavailable }
        self.queue = queue

        let library: MTLLibrary
        do { library = try device.makeLibrary(source: ShaderSource.metal, options: nil) } catch {
            throw RendererError.pipeline(error.localizedDescription)
        }

        let litVertex = MTLVertexDescriptor()
        litVertex.attributes[0].format = .float3
        litVertex.attributes[0].offset = 0
        litVertex.attributes[0].bufferIndex = 0
        litVertex.attributes[1].format = .float3
        litVertex.attributes[1].offset = 12
        litVertex.attributes[1].bufferIndex = 0
        litVertex.layouts[0].stride = 24

        let lit = MTLRenderPipelineDescriptor()
        lit.label = "hcg.basic-lit"
        lit.vertexFunction = library.makeFunction(name: "lit_vertex")
        lit.fragmentFunction = library.makeFunction(name: "lit_fragment")
        lit.vertexDescriptor = litVertex
        lit.colorAttachments[0].pixelFormat = MetalSceneRenderer.colorPixelFormat
        lit.depthAttachmentPixelFormat = MetalSceneRenderer.depthPixelFormat
        lit.rasterSampleCount = sampleCount

        let lineVertex = MTLVertexDescriptor()
        lineVertex.attributes[0].format = .float3
        lineVertex.attributes[0].offset = 0
        lineVertex.attributes[0].bufferIndex = 0
        lineVertex.attributes[1].format = .float4
        lineVertex.attributes[1].offset = 12
        lineVertex.attributes[1].bufferIndex = 0
        lineVertex.layouts[0].stride = 28

        let line = MTLRenderPipelineDescriptor()
        line.label = "hcg.lines"
        line.vertexFunction = library.makeFunction(name: "line_vertex")
        line.fragmentFunction = library.makeFunction(name: "line_fragment")
        line.vertexDescriptor = lineVertex
        line.colorAttachments[0].pixelFormat = MetalSceneRenderer.colorPixelFormat
        line.colorAttachments[0].isBlendingEnabled = true
        line.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        line.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        line.colorAttachments[0].sourceAlphaBlendFactor = .one
        line.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        line.depthAttachmentPixelFormat = MetalSceneRenderer.depthPixelFormat
        line.rasterSampleCount = sampleCount

        do {
            litPipeline = try device.makeRenderPipelineState(descriptor: lit)
            linePipeline = try device.makeRenderPipelineState(descriptor: line)
        } catch {
            throw RendererError.pipeline(error.localizedDescription)
        }

        let depth = MTLDepthStencilDescriptor()
        depth.depthCompareFunction = .less
        depth.isDepthWriteEnabled = true
        guard let ds = device.makeDepthStencilState(descriptor: depth) else { throw RendererError.pipeline("depth state") }
        depthState = ds
        let lineDepth = MTLDepthStencilDescriptor()
        lineDepth.depthCompareFunction = .lessEqual
        lineDepth.isDepthWriteEnabled = false
        guard let lds = device.makeDepthStencilState(descriptor: lineDepth) else { throw RendererError.pipeline("line depth state") }
        lineDepthState = lds
        super.init()
    }

    /// Picks the highest supported MSAA sample count up to 4.
    public static func preferredSampleCount(for device: MTLDevice) -> Int {
        device.supportsTextureSampleCount(4) ? 4 : 1
    }

    /// Configures an MTKView for this renderer.
    public func configure(_ view: MTKView, sampleCount: Int) {
        view.device = device
        view.colorPixelFormat = MetalSceneRenderer.colorPixelFormat
        view.depthStencilPixelFormat = MetalSceneRenderer.depthPixelFormat
        view.sampleCount = sampleCount
        view.preferredFramesPerSecond = 60
        view.enableSetNeedsDisplay = false
        view.isPaused = false
        view.framebufferOnly = true
        view.delegate = self
    }

    private func mesh(_ kind: MeshKind) -> (vertices: MTLBuffer, indices: MTLBuffer, count: Int)? {
        if let m = meshes[kind] { return m }
        let data = MeshFactory.mesh(for: kind)
        guard !data.indices.isEmpty,
              let vb = data.vertices.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }),
              let ib = data.indices.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) })
        else { return nil }
        let entry = (vb, ib, data.indices.count)
        meshes[kind] = entry
        return entry
    }

    // MARK: MTKViewDelegate

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    public func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let dt = lastTimestamp.map { now - $0 } ?? 0
        lastTimestamp = now
        if dt > 0 { onTick?(dt) }

        let pointsSize = view.bounds.size
        guard pointsSize.width > 1, pointsSize.height > 1, let frame = frameProvider?(pointsSize) else { return }
        let bg = frame.background.linear
        view.clearColor = MTLClearColor(red: bg.r, green: bg.g, blue: bg.b, alpha: 1)

        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let commandBuffer = queue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass)
        else { return }
        encoder.label = "HCG scene"

        var uniforms = frameUniforms(frame)
        encoder.setRenderPipelineState(litPipeline)
        encoder.setDepthStencilState(depthState)
        encoder.setFrontFacing(.counterClockwise)
        encoder.setCullMode(.none)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<GPUFrameUniforms>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<GPUFrameUniforms>.stride, index: 1)

        for item in frame.items {
            guard let m = mesh(item.mesh) else { continue }
            let normal = item.model.inverse?.transposed ?? item.model
            var object = GPUObjectUniforms(
                model: item.model.float4x4Value,
                normalMatrix: normal.float4x4Value,
                baseColor: item.baseColor.linearSIMD,
                emissive: item.emissive.linearSIMD,
                material: SIMD4<Float>(Float(item.metallic), Float(item.roughness), item.highlighted ? 1 : 0, item.unlit ? 1 : 0)
            )
            encoder.setVertexBuffer(m.vertices, offset: 0, index: 0)
            encoder.setVertexBytes(&object, length: MemoryLayout<GPUObjectUniforms>.stride, index: 2)
            encoder.setFragmentBytes(&object, length: MemoryLayout<GPUObjectUniforms>.stride, index: 2)
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: m.count, indexType: .uint32, indexBuffer: m.indices, indexBufferOffset: 0)
        }

        if !frame.lines.isEmpty {
            var lineData: [Float] = []
            lineData.reserveCapacity(frame.lines.count * 7)
            for v in frame.lines {
                let c = v.color.linear
                lineData += [Float(v.position.x), Float(v.position.y), Float(v.position.z), Float(c.r), Float(c.g), Float(c.b), Float(v.color.a)]
            }
            if let buffer = lineData.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }) {
                encoder.setRenderPipelineState(linePipeline)
                encoder.setDepthStencilState(lineDepthState)
                encoder.setVertexBuffer(buffer, offset: 0, index: 0)
                encoder.setVertexBytes(&uniforms, length: MemoryLayout<GPUFrameUniforms>.stride, index: 1)
                encoder.drawPrimitives(type: .line, vertexStart: 0, vertexCount: frame.lines.count)
            }
        }

        encoder.endEncoding()
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    private func frameUniforms(_ frame: RenderFrame) -> GPUFrameUniforms {
        var lights: [GPULight] = frame.lights.prefix(RenderFrame.maxLights).map { l in
            GPULight(
                positionOrDirection: l.isDirectional ? l.direction.simd4(0) : l.position.simd4(1),
                colorIntensity: { var c = l.color.linearSIMD; c.w = Float(l.intensity); return c }(),
                params: SIMD4<Float>(Float(l.range), 0, 0, 0)
            )
        }
        let count = Int32(lights.count)
        while lights.count < 4 { lights.append(.zero) }
        let ambient = frame.ambient.linearSIMD * Float(frame.ambientIntensity)
        return GPUFrameUniforms(
            viewProjection: (frame.projection * frame.view).float4x4Value,
            cameraPosition: frame.cameraPosition.simd4(1),
            ambient: SIMD4<Float>(ambient.x, ambient.y, ambient.z, 1),
            lightCount: SIMD4<Int32>(count, 0, 0, 0),
            lights: (lights[0], lights[1], lights[2], lights[3])
        )
    }
}
