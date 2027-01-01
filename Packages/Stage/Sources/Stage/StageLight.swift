import AppKit
import Metal
import QuartzCore
import Synchronization

/// Draws the moving background, the light along the screen's edge and notch, the smoke and the sparks.
@MainActor
final class StageLight {
    /// Must match `Scene` in the shader.
    struct Scene {
        var size: SIMD2<Float> = .zero
        /// Width and height of the notch in points. Zero on a screen without one.
        var notch: SIMD2<Float> = .zero
        var first = SIMD4<Float>.zero, second = SIMD4<Float>.zero, third = SIMD4<Float>.zero
        var time: Float = 0
        var scale: Float = 1
        /// 1 shortly after a track change, falling to 0.
        var surge: Float = 0
        /// The user's choice for the light along the edges. 1 is as designed, 0 is none.
        var glow: Float = 1
        /// The thin streaks that fly outwards. The test of readability leaves them out, as they pass in a moment.
        var sparks: Float = 1
        /// 1 when the password field of the lock screen shows through, 0 when all is solid.
        var open: Float = 0
        /// Where words and names stand: left, top, right and bottom in points. The light never gets too bright for them there.
        var words = SIMD4<Float>.zero, names = SIMD4<Float>.zero
        /// On the lock screen: the clock and the user. Zero on the desktop.
        var clock = SIMD4<Float>.zero, login = SIMD4<Float>.zero
        /// The password field, a capsule.
        var field = SIMD4<Float>.zero
    }

    static let pixelFormat = MTLPixelFormat.bgra8Unorm
    let device: any MTLDevice
    let queue: any MTLCommandQueue
    #if DEBUG
    /// Time that the graphics processor spent on our pictures, for the probe.
    let gpuSeconds = Mutex(0.0)
    #endif
    private let pipeline: any MTLRenderPipelineState

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw StageError.noDevice }
        let library = try device.makeLibrary(source: Self.source, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "stageVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "stageFragment")
        descriptor.colorAttachments[0].pixelFormat = Self.pixelFormat
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        (self.device, self.queue) = (device, queue)
    }

    /// The shader counts from the top.
    static func area(_ rect: CGRect, in size: CGSize) -> SIMD4<Float> { SIMD4(Float(rect.minX), Float(size.height - rect.maxY), Float(rect.maxX), Float(size.height - rect.minY)) }

    func encode(_ scene: Scene, into target: any MTLTexture) -> (any MTLCommandBuffer)? {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        var scene = scene
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&scene, length: MemoryLayout<Scene>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return buffer
    }

    enum StageError: Error { case noDevice }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Scene { float2 size, notch; float4 first, second, third; float time, scale, surge, glow, sparks, open; float4 words, names, clock, login, field; };

    vertex float4 stageVertex(uint id [[vertex_id]]) {
        return float4(id == 1 ? 3 : -1, id == 2 ? 3 : -1, 0, 1);
    }

    static float hash(float2 p) { return fract(sin(dot(p, float2(41.31, 289.17))) * 43758.5453); }

    static float noise(float2 p) {
        float2 i = floor(p), f = fract(p);
        f = f * f * (3 - 2 * f);
        return mix(mix(hash(i), hash(i + float2(1, 0)), f.x), mix(hash(i + float2(0, 1)), hash(i + 1), f.x), f.y);
    }

    static float cloud(float2 p) { return noise(p) * 0.6 + noise(p * 2.1 + 7.3) * 0.28 + noise(p * 4.3 + 1.9) * 0.12; }

    static float box(float2 p, float2 half_, float r) {
        float2 q = abs(p) - half_ + r;
        return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
    }

    static float3 vivid(float3 c, float amount) { return max(mix(float3(dot(c, float3(0.3, 0.59, 0.11))), c, amount), 0.0); }

    // 1 inside the area, falling to 0 around it.
    static float inside(float2 p, float4 area, float soft) {
        float2 half_ = (area.zw - area.xy) / 2;
        return half_.x <= 0 ? 0 : 1 - smoothstep(0.0, soft, box(p - (area.xy + area.zw) / 2, half_, 0));
    }

    // Holds the brightness below a limit. Darker colours stay as they are.
    static float3 held(float3 c, float limit) {
        float light = dot(pow(saturate(c), 2.2), float3(0.2126, 0.7152, 0.0722)), x = light / limit;
        return saturate(c) * pow(1 + x * x * x * x, -0.25 / 2.2);
    }

    // Colours around the edge, one after the other without a seam.
    static float3 around(float turn, constant Scene &s) {
        float t = fract(turn) * 3;
        float3 a = s.first.rgb, b = s.second.rgb, c = s.third.rgb;
        float f = smoothstep(0.0, 1.0, fract(t));
        return t < 1 ? mix(a, b, f) : t < 2 ? mix(b, c, f) : mix(c, a, f);
    }

    fragment float4 stageFragment(float4 position [[position]], constant Scene &s [[buffer(0)]]) {
        float2 p = position.xy / s.scale, centre = s.size / 2;
        float2 uv = p / s.size;
        float t = s.time;

        // Background: three slow pools of the cover's colours, kept dark for the text.
        float2 w = uv + 0.09 * float2(sin(uv.y * 5 + t * 0.21), cos(uv.x * 4 - t * 0.17));
        float a = 1 / (0.05 + dot(w - float2(0.22 + 0.08 * sin(t * 0.11), 0.42), w - float2(0.22 + 0.08 * sin(t * 0.11), 0.42)) * 3);
        float b = 1 / (0.05 + dot(w - float2(0.74, 0.3 + 0.1 * cos(t * 0.13)), w - float2(0.74, 0.3 + 0.1 * cos(t * 0.13))) * 3);
        float c = 1 / (0.05 + dot(w - float2(0.55 + 0.1 * cos(t * 0.09), 0.95), w - float2(0.55 + 0.1 * cos(t * 0.09), 0.95)) * 3);
        float3 pool = (s.first.rgb * a + s.second.rgb * b + s.third.rgb * c) / (a + b + c);
        float fade = 1 - smoothstep(0.25, 0.95, length((uv - 0.5) * float2(1.15, 1.25)));
        float3 colour = min(vivid(pool, 1.7), 1.0) * (0.06 + 0.36 * fade);

        // Distance to the nearest edge of the screen or of the notch.
        float edge = -box(p - centre, centre, 12);
        float hole = s.notch.x > 0 ? box(p - float2(centre.x, 0), float2(s.notch.x / 2, s.notch.y), 10) : 1e4;
        if (hole < 0) return float4(0, 0, 0, 1);
        edge = min(edge, hole);

        // Two bright stretches wander around the screen in opposite directions.
        float2 from = (p - centre) / centre;
        float turn = atan2(from.y, from.x) / 6.28318;
        float walk = pow(0.5 + 0.5 * cos(6.28318 * (turn - t * 0.055)), 2.0) + 0.6 * pow(0.5 + 0.5 * cos(6.28318 * (turn + t * 0.034 + 0.4)), 4.0);
        float uneven = cloud(p * 0.007 + float2(t * 0.22, -t * 0.16));
        float power = 0.42 + 0.7 * walk;
        // Steady, except for a short flare when the track changes.
        float swell = 0.27 + s.surge * 0.8;

        float reach = (9 + 46 * uneven * power) * (1 + 0.95 * swell) * (0.55 + 0.45 * s.glow);
        // Every side shines by itself and they add up, which keeps the corners free of creases.
        float4 sides = 1 - exp(-float4(p, s.size - p) / reach);
        float glow = (1 - sides.x * sides.y * sides.z * sides.w * (1 - exp(-hole / reach))) * power * (0.62 + 0.6 * swell);
        float core = exp(-edge / (1.3 + 1.9 * swell * power)) * (0.3 + 0.7 * power) * (0.6 + 0.5 * swell);
        float3 light = around(turn + t * 0.02, s);
        light = vivid(light / max(max(light.r, max(light.g, light.b)), 0.25), 1.5);
        colour += (light * glow + mix(light, float3(1), 0.6) * core) * s.glow;

        // Smoke: soft folds in a slow cloud, only near the edge.
        float2 q = p * 0.0028;
        q += 0.9 * float2(cloud(q * 1.3 + t * 0.05), cloud(q * 1.3 + 9 - t * 0.04));
        float fold = exp(-abs(cloud(q + t * 0.03) - 0.5) * 26);
        float near = smoothstep(s.size.y * 0.3, 30.0, edge) * smoothstep(0.42, 0.7, cloud(p * 0.0021 + 20 + t * 0.05));
        colour += mix(light, float3(1), 0.4) * fold * fold * near * (0.1 + 0.1 * swell) * s.glow;

        // 4.5 : 1 for the words, and for the names below the cover, which are fainter.
        colour = mix(colour, held(colour, 0.155), inside(p, s.words, s.size.y * 0.07));
        colour = mix(colour, held(colour, 0.075), inside(p, s.names, s.size.y * 0.05));
        colour = mix(colour, held(colour, 0.155), inside(p, s.clock, s.size.y * 0.05));
        colour = mix(colour, held(colour, 0.075), inside(p, s.login, s.size.y * 0.05));

        // Sparks: each direction holds one streak that flies outward and dies at the edge.
        float2 ray = p - float2(s.size.x * 0.64, centre.y);
        float bins = 90, angle = (atan2(ray.y, ray.x) / 6.28318 + 0.5) * bins, bin = floor(angle), far = length(ray);
        float seed = hash(float2(bin, 3.7)), age = t * (0.16 + 0.2 * seed) + seed * 13, round_ = floor(age), life = fract(age);
        if (hash(float2(bin, round_)) > 0.62) {
            float head = mix(s.size.y * 0.25, s.size.x * 0.62, life * life), length_ = 10 + 46 * life;
            float across = (fract(angle) - 0.2 - 0.6 * hash(float2(bin, round_ + 5))) * 6.28318 / bins * far;
            float along = smoothstep(head - length_, head, far) * step(far, head);
            colour += mix(light, float3(1), 0.6) * exp(-across * across * 1.6) * along * sin(life * 3.14159) * 0.55 * min(s.glow, 1.0) * s.sparks;
        }

        // A little grain hides the steps in dark gradients.
        colour += (hash(p + fract(t)) - 0.5) / 180;
        if (s.open <= 0) return float4(saturate(colour), 1);

        // One point smaller than the field, so no wallpaper shows at its edge.
        float2 half_ = (s.field.zw - s.field.xy) / 2 - 1;
        float cover = 1 - s.open * (1 - smoothstep(-0.5, 0.5, box(p - (s.field.xy + s.field.zw) / 2, half_, half_.y)));
        return float4(saturate(colour) * cover, cover);
    }
    """
}
