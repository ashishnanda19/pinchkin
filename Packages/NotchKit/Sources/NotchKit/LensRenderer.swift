import CoreVideo
import DesignSystem
import Metal
import QuartzCore

/// Draws the picture behind the panel as if seen through a slab of glass with a rounded rim.
@MainActor
final class LensRenderer {
    /// Must match `Lens` in the shader: two pairs of floats, then eight floats.
    struct Uniforms {
        /// Size of the drawing in points, and of the panel, which sits centred at its top.
        var view: SIMD2<Float>
        var panel: SIMD2<Float>
        var radius: Float
        var scale: Float
        var rim = Float(PanelGlass.lensRim)
        var pull = Float(PanelGlass.lensPull)
        var split = Float(PanelGlass.lensSplit)
        var scatter = Float(PanelGlass.lensScatter)
        var glow = Float(PanelGlass.lensGlow)
        var brightness = Float(PanelGlass.lensBrightness)

        init(view: CGSize, form: NotchForm, scale: CGFloat) {
            self.view = SIMD2(Float(view.width), Float(view.height))
            panel = SIMD2(Float(max(form.size.width, 1)), Float(max(form.size.height, 1)))
            radius = Float(min(max(form.bottomRadius, 0), form.size.width / 2, form.size.height))
            self.scale = Float(scale)
        }
    }

    static let pixelFormat = MTLPixelFormat.bgra8Unorm

    let device: any MTLDevice
    private let queue: any MTLCommandQueue
    private let pipeline: any MTLRenderPipelineState
    private let textures: CVMetalTextureCache

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw LensError.noDevice }
        // Compiled here rather than at build time, which would need Xcode's separate Metal toolchain.
        let library = try device.makeLibrary(source: Self.source, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "lensVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "lensFragment")
        descriptor.colorAttachments[0].pixelFormat = Self.pixelFormat
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
        guard let cache else { throw LensError.noDevice }
        (self.device, self.queue, textures) = (device, queue, cache)
    }

    func texture(from buffer: CVPixelBuffer) -> CVMetalTexture? {
        var texture: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(nil, textures, buffer, nil, Self.pixelFormat,
                                                  CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer), 0, &texture)
        return texture
    }

    func forgetTextures() { CVMetalTextureCacheFlush(textures, 0) }

    /// Encodes one picture. The caller commits the returned buffer.
    func encode(_ source: any MTLTexture, uniforms: Uniforms, into target: any MTLTexture) -> (any MTLCommandBuffer)? {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        var uniforms = uniforms
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(source, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return buffer
    }

    enum LensError: Error { case noDevice }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Lens { float2 view, panel; float radius, scale, rim, pull, split, scatter, glow, brightness; };

    vertex float4 lensVertex(uint id [[vertex_id]]) {
        return float4(id == 1 ? 3 : -1, id == 2 ? 3 : -1, 0, 1);
    }

    // Distance to the nearest side or bottom edge, and the direction towards it.
    // The top is joined to the notch, so it does not count as an edge.
    static float3 edge(float2 p, constant Lens &lens) {
        float side = p.x < lens.panel.x / 2 ? -1 : 1;
        float2 q = float2(abs(p.x - lens.panel.x / 2) - (lens.panel.x / 2 - lens.radius), p.y - (lens.panel.y - lens.radius));
        if (q.x > 0 && q.y > 0) {
            float l = max(length(q), 1e-4);
            return float3(lens.radius - l, side * q.x / l, q.y / l);
        }
        return q.x > q.y ? float3(lens.radius - q.x, side, 0) : float3(lens.radius - q.y, 0, 1);
    }

    fragment float4 lensFragment(float4 position [[position]], texture2d<float> back [[texture(0)]], constant Lens &lens [[buffer(0)]]) {
        constexpr sampler smooth(filter::linear, address::clamp_to_edge);
        float2 p = position.xy / lens.scale;
        float3 e = edge(p - float2((lens.view.x - lens.panel.x) / 2, 0), lens);
        // Flat in the middle, steeper towards the edge, like the side of a circle.
        float t = clamp(1 - e.x / lens.rim, 0.0, 1.0);
        float slope = 1 - sqrt(max(0.0, 1 - t * t));
        // The rim scatters more than the flat middle.
        float spread = lens.scatter * (1 + slope);

        float3 colour = 0;
        float total = 0;
        const int taps = 14;
        for (int i = 0; i < taps; i++) {
            // A spiral of samples, weighted like a Gaussian.
            float r = sqrt((i + 0.5) / taps) * 2.2, angle = i * 2.39996;
            float weight = exp(-r * r / 2);
            float2 offset = float2(cos(angle), sin(angle)) * r * spread;
            // Each colour bends by a different amount, which gives the coloured fringes.
            for (int c = 0; c < 3; c++) {
                float pull = lens.pull * slope * (1 + lens.split * (c - 1));
                colour[c] += weight * back.sample(smooth, (p - e.yz * pull + offset) / lens.view)[c];
            }
            total += weight;
        }
        return float4(colour / total * lens.brightness * (1 + lens.glow * slope), 1);
    }
    """
}
