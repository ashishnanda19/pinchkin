import AppKit
import DesignSystem
import Metal
import QuartzCore
import SwiftUI

/// Turns one cover into the next: the old one melts into liquid light in the song's colours, and the new one forms out of it.
/// Works on pictures of the cover with an empty margin around it, into which the light can flow.
@MainActor
final class PosterDissolve {
    /// Must match `Melt` in the shader.
    struct Melt {
        /// Side of the cover and width of the margin, as parts of the whole picture.
        var side: Float = 0, margin: Float = 0
        /// 0 shows the old cover exactly, 1 the new one.
        var progress: Float = 0
        var time: Float = 0
        var first = SIMD4<Float>.zero, second = SIMD4<Float>.zero, third = SIMD4<Float>.zero
    }

    /// Width of the margin, as a part of the cover's side.
    static let margin: CGFloat = 0.24
    static let corner: CGFloat = 16

    private let light: StageLight
    private let pipeline: any MTLRenderPipelineState
    private let sampler: any MTLSamplerState

    init(light: StageLight) throws {
        let library = try light.device.makeLibrary(source: Self.source, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "meltVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "liquidDissolve")
        descriptor.colorAttachments[0].pixelFormat = StageLight.pixelFormat
        let sampling = MTLSamplerDescriptor()
        (sampling.minFilter, sampling.magFilter) = (.linear, .linear)
        (sampling.sAddressMode, sampling.tAddressMode) = (.clampToZero, .clampToZero)
        guard let sampler = light.device.makeSamplerState(descriptor: sampling) else { throw StageLight.StageError.noDevice }
        pipeline = try light.device.makeRenderPipelineState(descriptor: descriptor)
        (self.light, self.sampler) = (light, sampler)
    }

    /// An empty picture that can be drawn into and read.
    func canvas(pixels: Int) -> (any MTLTexture)? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: StageLight.pixelFormat, width: pixels, height: pixels, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        return light.device.makeTexture(descriptor: descriptor)
    }

    /// The cover as the poster shows it, with its round corners and the margin. Without a cover it is the plain card with `note`.
    func canvas(of artwork: CGImage?, note: CGImage?, noteSize: CGSize, side: CGFloat, scale: CGFloat) -> (any MTLTexture)? {
        let whole = side * (1 + 2 * Self.margin), pixels = Int((whole * scale).rounded())
        guard pixels > 0, let texture = canvas(pixels: pixels), let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: pixels * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.interpolationQuality = .high
        let card = CGRect(x: side * Self.margin, y: side * Self.margin, width: side, height: side)
        context.addPath(Path(roundedRect: card, cornerRadius: Self.corner, style: .continuous).cgPath)
        context.clip()
        context.setFillColor(Palette.surface.color.cgColor ?? .black)
        context.fill(card)
        if let artwork, artwork.width > 0, artwork.height > 0 {
            let fill = max(side / CGFloat(artwork.width), side / CGFloat(artwork.height))
            let size = CGSize(width: CGFloat(artwork.width) * fill, height: CGFloat(artwork.height) * fill)
            context.draw(artwork, in: CGRect(x: card.midX - size.width / 2, y: card.midY - size.height / 2, width: size.width, height: size.height))
        } else if let note {
            context.draw(note, in: CGRect(x: card.midX - noteSize.width / 2, y: card.midY - noteSize.height / 2, width: noteSize.width, height: noteSize.height))
        }
        guard let bytes = context.data else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, pixels, pixels), mipmapLevel: 0, withBytes: bytes, bytesPerRow: pixels * 4)
        return texture
    }

    func encode(_ melt: Melt, from old: any MTLTexture, to new: any MTLTexture, into target: any MTLTexture) -> (any MTLCommandBuffer)? {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let buffer = light.queue.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        var melt = melt
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&melt, length: MemoryLayout<Melt>.stride, index: 0)
        encoder.setFragmentTexture(old, index: 0)
        encoder.setFragmentTexture(new, index: 1)
        encoder.setFragmentSamplerState(sampler, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return buffer
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Melt { float side, margin, progress, time; float4 first, second, third; };
    struct Corner { float4 position [[position]]; float2 uv; };

    vertex Corner meltVertex(uint id [[vertex_id]]) {
        float2 p = float2(id == 1 ? 3 : -1, id == 2 ? 3 : -1);
        return { float4(p, 0, 1), float2(p.x + 1, 1 - p.y) / 2 };
    }

    static float hash(float2 p) { return fract(sin(dot(p, float2(41.31, 289.17))) * 43758.5453); }

    static float noise(float2 p) {
        float2 i = floor(p), f = fract(p);
        f = f * f * f * (f * (f * 6 - 15) + 10);
        return mix(mix(hash(i), hash(i + float2(1, 0)), f.x), mix(hash(i + float2(0, 1)), hash(i + 1), f.x), f.y);
    }

    // About 0 to 1, spread evenly enough that a rising threshold eats the picture steadily.
    static float cloud(float2 p) { return saturate((noise(p) * 0.6 + noise(p * 2.1 + 7.3) * 0.28 + noise(p * 4.3 + 1.9) * 0.12 - 0.18) / 0.64); }

    fragment float4 liquidDissolve(Corner in [[stage_in]], constant Melt &m [[buffer(0)]],
                                   texture2d<float> before [[texture(0)]], texture2d<float> after [[texture(1)]], sampler s [[sampler(0)]]) {
        float t = saturate(m.progress);
        if (t <= 0) { return before.sample(s, in.uv); }
        if (t >= 1) { return after.sample(s, in.uv); }
        // 0 to 1 across the cover itself.
        float2 p = (in.uv - m.margin) / m.side;
        float melting = smoothstep(0.0, 0.62, t), forming = smoothstep(0.36, 1.0, t);
        float2 flow = float2(cloud(p * 2.2 + float2(4, m.time * 0.5)), cloud(p * 2.2 + float2(9 - m.time * 0.4, 3))) - 0.5;

        // The old cover runs downwards while holes open in it; the new one settles into place.
        float eaten = cloud(p * 2.3 + float2(0, -0.35 * t)), grown = cloud(p * 2.1 + 5.5);
        float low = -0.12 + 1.24 * melting, high = -0.12 + 1.24 * forming;
        float keep = smoothstep(low - 0.1, low + 0.1, eaten), come = 1 - smoothstep(high - 0.1, high + 0.1, grown);
        float4 a = before.sample(s, in.uv + (flow * 0.42 - float2(0, 0.1 * eaten)) * melting * melting * m.side) * keep;
        float4 b = after.sample(s, in.uv + flow * 0.3 * (1 - forming) * (1 - forming) * m.side) * come;

        // Between the two there is light: a soft drop that wobbles, and shines beyond the edges of the cover.
        float amount = smoothstep(0.0, 0.2, t) * (1 - smoothstep(0.78, 1.0, t));
        float2 q = abs(p - 0.5) - 0.26;
        float away = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - 0.23 + (cloud(p * 1.5 + m.time * 0.45) - 0.5) * 0.16;
        float2 rim = min(in.uv, 1 - in.uv);
        // Nothing may reach the border of the picture, or its straight edge would show.
        float border = smoothstep(0.0, 0.08, min(rim.x, rim.y));
        float halo = exp(-max(away, 0.0) * 13) * 0.55 * border;
        float body = max(smoothstep(0.05, -0.05, away), halo) * amount;
        float wave = cloud(p * 1.1 + flow * 0.9 + m.time * 0.3), other = cloud(p * 1.2 - flow * 0.8 + 11 - m.time * 0.25);
        float3 colour = mix(mix(m.first.rgb, m.second.rgb, smoothstep(0.2, 0.8, wave)), m.third.rgb, smoothstep(0.4, 0.95, other));
        colour /= max(max(colour.r, max(colour.g, colour.b)), 0.35);
        // Broad soft folds, like light on the surface of a liquid.
        float fold = exp(-abs(cloud(p * 1.4 + flow * 1.3 + m.time * 0.2) - 0.5) * 8);
        float3 lit = colour * (0.64 + 0.28 * wave) + mix(colour, float3(1), 0.6) * fold * 0.34;

        // The rims of both covers glow while they dissolve.
        float rims = (exp(-abs(eaten - low) * 13) * a.a * (1 - keep * keep) + exp(-abs(grown - high) * 13) * b.a) * amount * border;
        float4 result = float4(lit * body, body);
        result = a + result * (1 - a.a);
        result = b + result * (1 - b.a);
        result.rgb += mix(colour, float3(1), 0.4) * rims * 0.8;
        result.a = saturate(max(result.a, rims * 0.5));
        return float4(min(result.rgb, result.a), result.a);
    }
    """
}
