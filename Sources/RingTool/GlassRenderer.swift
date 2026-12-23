import AppKit
import IOSurface
import Metal

/// Matches `Uniforms` in the shader source.
struct GlassUniforms {
    /// Swell centre and radius; w = 1 leaves out the outer ring.
    var focus = SIMD4<Float>(0, 0, -400, 0)
    var near = SIMD4<Float>(0, -400, 0, 0)
    var ripple = SIMD4<Float>(0, 0, 0, 0)
    /// Bend width, bend amount, frost at the rim, distance over which full frost sets in.
    var glass = SIMD4<Float>(15, 17, 0.6, 16)
    var size = SIMD2<Float>(0, 0)
    var light = SIMD2<Float>(-0.65, -0.85)
    var open: Float = 0
    var dark: Float = 0
    var maxOffset: Float = 72
    var rot: Float = 0
    /// Rim falloff, rim line, sheen and shading; see `GlassStyle.face`.
    var look = SIMD4<Float>(34, 1, 1, 1)
}

/// Draws the lens map, frost ramp, light and outline into IOSurfaces that layers show directly, so
/// everything changes in the same Core Animation commit as the pins.
@MainActor
final class GlassRenderer {
    struct Frame { let map, frost, face, mask: Target }
    final class Target {
        let surface: IOSurface
        let texture: MTLTexture
        init?(device: MTLDevice, width: Int, height: Int, format: MTLPixelFormat) {
            let half = format == .rgba16Float
            guard let surface = IOSurface(properties: [.width: width, .height: height, .bytesPerElement: half ? 8 : 4,
                                                       .pixelFormat: half ? 0x5247_6841 as UInt32 : kCVPixelFormatType_32BGRA]) else { return nil }
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
            d.usage = [.renderTarget]; d.storageMode = .shared
            guard let texture = device.makeTexture(descriptor: d, iosurface: surface, plane: 0) else { return nil }
            self.surface = surface; self.texture = texture
        }
    }

    private let queue: MTLCommandQueue
    private let lens, face: MTLRenderPipelineState
    private var frames: [Frame] = []
    private var next = 0

    init?(size: CGSize, scale: CGFloat) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        self.queue = queue
        do {
            let library = try device.makeLibrary(source: shaderSource, options: nil)
            func pipeline(_ name: String, _ formats: [MTLPixelFormat]) throws -> MTLRenderPipelineState {
                let d = MTLRenderPipelineDescriptor()
                d.vertexFunction = library.makeFunction(name: "fullscreen"); d.fragmentFunction = library.makeFunction(name: name)
                for (i, f) in formats.enumerated() { d.colorAttachments[i].pixelFormat = f }
                return try device.makeRenderPipelineState(descriptor: d)
            }
            lens = try pipeline("lensFragment", [.rgba16Float, .bgra8Unorm])
            face = try pipeline("faceFragment", [.bgra8Unorm, .bgra8Unorm])
        } catch { NSLog("Glass Ring: shader error %@", "\(error)"); return nil }
        let w = Int(size.width), h = Int(size.height), W = Int(size.width * scale), H = Int(size.height * scale)
        for _ in 0..<3 {
            guard let map = Target(device: device, width: w, height: h, format: .rgba16Float), let frost = Target(device: device, width: w, height: h, format: .bgra8Unorm),
                  let face = Target(device: device, width: W, height: H, format: .bgra8Unorm), let mask = Target(device: device, width: W, height: H, format: .bgra8Unorm) else { return nil }
            frames.append(Frame(map: map, frost: frost, face: face, mask: mask))
        }
    }

    func render(_ uniforms: GlassUniforms) -> Frame? {
        let frame = frames[next]; next = (next + 1) % frames.count
        guard let buffer = queue.makeCommandBuffer() else { return nil }
        var u = uniforms
        for (state, a, b) in [(lens, frame.map, frame.frost), (face, frame.face, frame.mask)] {
            let pass = MTLRenderPassDescriptor()
            for (i, t) in [a, b].enumerated() { pass.colorAttachments[i].texture = t.texture; pass.colorAttachments[i].loadAction = .dontCare; pass.colorAttachments[i].storeAction = .store }
            guard let e = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
            e.setRenderPipelineState(state); e.setFragmentBytes(&u, length: MemoryLayout<GlassUniforms>.stride, index: 0)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding()
        }
        buffer.commit(); buffer.waitUntilCompleted()
        return frame
    }
}
