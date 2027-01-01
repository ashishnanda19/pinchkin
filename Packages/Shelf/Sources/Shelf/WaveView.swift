import AppKit
import CoreVideo
import Metal
import QuartzCore
import ScreenCaptureKit

/// Draws the wave of light of `WaveMoment` over the whole screen.
@MainActor
final class WaveRenderer {
    /// Must match `Wave` in the shader.
    struct Uniforms {
        var size: SIMD2<Float>, source: SIMD2<Float>
        var scale: Float, glow: Float, rainbow: Float, colour: Float, front: Float, milk: Float, rim: Float, haze: Float
        /// 1 with a picture of the screen, which can then be bent.
        var hasBack: Float
        private var unused: Float = 0

        init(size: CGSize, source: CGPoint, scale: CGFloat, moment: WaveMoment, hasBack: Bool) {
            (self.size, self.source, self.scale) = (SIMD2(Float(size.width), Float(size.height)), SIMD2(Float(source.x), Float(source.y)), Float(scale))
            (glow, rainbow, colour) = (Float(moment.glow), Float(moment.rainbow), Float(moment.colour))
            (front, milk, rim, haze) = (Float(moment.front), Float(moment.milk), Float(moment.rim), Float(moment.haze))
            self.hasBack = hasBack ? 1 : 0
        }
    }

    static let pixelFormat = MTLPixelFormat.bgra8Unorm
    let device: any MTLDevice
    private let queue: any MTLCommandQueue
    private let pipeline: any MTLRenderPipelineState
    private let empty: any MTLTexture

    /// nil on a Mac that cannot draw it. Takes a moment the first time, so it is made when AirDrop is likely to be used.
    static let shared: WaveRenderer? = WaveRenderer()

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              // Compiled here rather than at build time, which would need Xcode's separate Metal toolchain.
              let library = try? device.makeLibrary(source: Self.source, options: nil) else { return nil }
        let wish = MTLRenderPipelineDescriptor()
        wish.vertexFunction = library.makeFunction(name: "waveVertex")
        wish.fragmentFunction = library.makeFunction(name: "waveFragment")
        wish.colorAttachments[0].pixelFormat = Self.pixelFormat
        let none = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.pixelFormat, width: 1, height: 1, mipmapped: false)
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: wish), let empty = device.makeTexture(descriptor: none) else { return nil }
        (self.device, self.queue, self.pipeline, self.empty) = (device, queue, pipeline, empty)
    }

    /// The picture of the screen in several sizes, which makes blurring cheap.
    func texture(of picture: ScreenPicture) -> (any MTLTexture)? {
        let (width, height) = (CVPixelBufferGetWidth(picture.pixels), CVPixelBufferGetHeight(picture.pixels))
        let wish = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.pixelFormat, width: width, height: height, mipmapped: true)
        guard let texture = device.makeTexture(descriptor: wish) else { return nil }
        CVPixelBufferLockBaseAddress(picture.pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(picture.pixels, .readOnly) }
        guard let bytes = CVPixelBufferGetBaseAddress(picture.pixels), let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeBlitCommandEncoder() else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: bytes, bytesPerRow: CVPixelBufferGetBytesPerRow(picture.pixels))
        encoder.generateMipmaps(for: texture)
        encoder.endEncoding()
        buffer.commit()
        return texture
    }

    func draw(_ uniforms: Uniforms, back: (any MTLTexture)?, into target: any MTLTexture) -> (any MTLCommandBuffer)? {
        let pass = MTLRenderPassDescriptor()
        (pass.colorAttachments[0].texture, pass.colorAttachments[0].loadAction, pass.colorAttachments[0].storeAction) = (target, .dontCare, .store)
        guard let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        var uniforms = uniforms
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(back ?? empty, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return buffer
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Wave { float2 size, source; float scale, glow, rainbow, colour, front, milk, rim, haze, hasBack, unused; };

    vertex float4 waveVertex(uint id [[vertex_id]]) { return float4(id == 1 ? 3 : -1, id == 2 ? 3 : -1, 0, 1); }

    static float bell(float x, float width) { return exp(-x * x / (width * width)); }

    // From blue, next to the source, over green and red to violet.
    static float3 rainbow(float x) {
        const float3 tones[6] = { float3(0.2, 0.52, 1), float3(0.3, 0.85, 0.95), float3(0.58, 0.97, 0.66), float3(1, 0.92, 0.56), float3(1, 0.55, 0.5), float3(0.72, 0.42, 0.88) };
        float3 sum = 0;
        float total = 0;
        for (int i = 0; i < 6; i++) {
            float weight = bell(x - (i + 0.5) / 6, 0.15);
            sum += tones[i] * weight;
            total += weight;
        }
        return sum / max(total, 1e-4);
    }

    fragment float4 waveFragment(float4 position [[position]], texture2d<float> back [[texture(0)]], constant Wave &wave [[buffer(0)]]) {
        constexpr sampler smooth(filter::linear, mip_filter::linear, address::mirrored_repeat);
        float2 p = position.xy / wave.scale;
        // The middle of all circles lies a little outside the screen, so that d is 0 at the edge.
        const float outside = 0.13;
        float side = wave.source.x > wave.size.x / 2 ? 1 : -1;
        float2 way = (p - wave.source) / wave.size.x - float2(side * outside, 0);
        float far = length(way), d = far - outside;
        float2 out = way / max(far, 1e-4);
        float behind = d - wave.front;

        float4 light = 0;
        float bend = bell(behind, 0.05) * wave.rim;
        if (wave.hasBack > 0) {
            // Ahead of the bubble the screen blurs the more, the farther away. The rim pushes the picture outwards, each colour a little differently.
            float blur = wave.haze * (0.55 + 0.45 * smoothstep(-0.1, 0.3, behind)), cover = smoothstep(0.0, 0.12, max(wave.haze, bend));
            float reach = blur * 11, level = log2(1 + reach * wave.scale * 0.45);
            float2 push = out * bend * 62;
            float3 sum = 0;
            float total = 0;
            for (int i = 0; i < 9; i++) {
                float r = sqrt((i + 0.5) / 9) * 1.9, angle = i * 2.39996, weight = exp(-r * r / 2);
                float2 offset = float2(cos(angle), sin(angle)) * r * reach;
                for (int c = 0; c < 3; c++) sum[c] += weight * back.sample(smooth, (p - push * (1 + 0.16 * (c - 1)) + offset) / wave.size, metal::level(level))[c];
                total += weight;
            }
            light = float4(sum / total, 1) * cover;
        }

        // What the light has not reached yet gets darker.
        float dark = 0.46 * wave.haze * smoothstep(wave.rainbow - 0.12, wave.rainbow + 0.42, d);
        light = light * (1 - dark) + float4(0, 0, 0, dark);

        // The rainbow: half of it lies over the picture, half is added to it.
        float x = (d - wave.rainbow) / 0.62 + 0.5;
        float band = wave.colour * smoothstep(0.0, 0.3, x) * (1 - smoothstep(0.62, 1.0, x));
        float3 tone = rainbow(clamp(x, 0.0, 1.0));
        float veil = 0.38 * band;
        light = light * (1 - veil * 0.55) + float4(tone * veil, veil * 0.55);
        light.rgb += tone * band * 0.08;

        // Light at the edge, before and while the bubble comes out.
        float edge = wave.glow * (0.9 * bell(max(d, 0.0), 0.035 + 0.05 * wave.glow) + 0.35 * bell(max(d, 0.0), 0.16));
        light = light * (1 - edge * 0.8) + float4(float3(0.84, 0.92, 1) * edge, edge * 0.8);

        // The inside of the bubble: white at first, then milky, and always brightest next to its rim.
        if (wave.rim > 0) {
            float inside = 1 - smoothstep(-0.03, 0.012, behind);
            float milk = inside * wave.milk * mix(0.8, 1.0, smoothstep(-0.5, 0.0, behind));
            float3 white = mix(float3(0.93, 0.92, 1), float3(1, 0.985, 0.98), smoothstep(-0.45, -0.05, behind));
            light = light * (1 - milk) + float4(white * milk, milk);

            // The rim: one line of light for each colour, side by side, as a prism would.
            // It gets wider and softer while it fades, and bluer, because the blue lies inside.
            float thin = 0.02 + 0.035 * (1 - wave.rim);
            float3 rim = float3(bell(behind - 0.014, thin), bell(behind - 0.004, thin), bell(behind + 0.007, thin * 1.1));
            float3 soft = float3(0.5, 0.76, 1) * bell(behind + 0.02, 0.1);
            light.rgb += (rim * float3(0.34, 0.42, 0.52) + soft * 0.26) * wave.rim;
        }

        // Without this grain the soft light shows steps.
        float grain = fract(sin(dot(position.xy, float2(12.9898, 78.233))) * 43758.5453) - 0.5;
        light.rgb += grain * 1.6 / 255 * step(0.002, light.a);
        return saturate(light);
    }
    """
}

/// One picture of a screen. It is only looked at, and gone when the wave is.
struct ScreenPicture: @unchecked Sendable {
    let pixels: CVPixelBuffer

    /// nil when macOS does not allow it or does not answer quickly. Nothing is asked of the user here.
    static func take(of display: CGDirectDisplayID, scale: CGFloat) async -> ScreenPicture? {
        guard CGPreflightScreenCaptureAccess() else { return nil }
        return await withTaskGroup(of: ScreenPicture?.self) { group in
            group.addTask { await picture(of: display, scale: scale) }
            group.addTask {
                try? await Task.sleep(for: .milliseconds(450))
                return nil
            }
            defer { group.cancelAll() }
            return await group.next() ?? nil
        }
    }

    private static func picture(of display: CGDirectDisplayID, scale: CGFloat) async -> ScreenPicture? {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true), let screen = content.displays.first(where: { $0.displayID == display }) else { return nil }
        let wish = SCStreamConfiguration()
        (wish.width, wish.height) = (Int(CGFloat(screen.width) * scale), Int(CGFloat(screen.height) * scale))
        (wish.pixelFormat, wish.colorSpaceName, wish.showsCursor) = (kCVPixelFormatType_32BGRA, WaveView.colorSpace, false)
        guard let taken = try? await SCScreenshotManager.captureSampleBuffer(contentFilter: SCContentFilter(display: screen, excludingWindows: []), configuration: wish), let pixels = taken.imageBuffer else { return nil }
        return ScreenPicture(pixels: pixels)
    }
}

/// Shows the wave from its first moment to its last, in step with the display.
@MainActor
final class WaveView: NSView {
    nonisolated static var colorSpace: CFString { CGColorSpace.displayP3 }
    private let renderer: WaveRenderer
    private let metal = CAMetalLayer()
    private let back: (any MTLTexture)?
    /// Blurs what is behind the window when there is no picture of the screen.
    private let blur: NSVisualEffectView?
    private let source: CGPoint
    private var link: CADisplayLink?
    private var began: CFTimeInterval?
    /// How many pictures were drawn, for the probe.
    private(set) var pictures = 0

    /// `source` counts from the top left.
    init(renderer: WaveRenderer, size: CGSize, scale: CGFloat, source: CGPoint, picture: ScreenPicture?) {
        (self.renderer, self.source, back) = (renderer, source, picture.flatMap(renderer.texture))
        blur = back == nil ? NSVisualEffectView(frame: CGRect(origin: .zero, size: size)) : nil
        super.init(frame: CGRect(origin: .zero, size: size))
        wantsLayer = true
        if let blur {
            (blur.material, blur.blendingMode, blur.state, blur.alphaValue) = (.fullScreenUI, .behindWindow, .active, 0)
            addSubview(blur)
        }
        let light = NSView(frame: bounds)
        light.layer = metal
        light.wantsLayer = true
        (metal.device, metal.pixelFormat, metal.isOpaque, metal.framebufferOnly) = (renderer.device, WaveRenderer.pixelFormat, false, true)
        (metal.contentsScale, metal.drawableSize, metal.colorspace) = (scale, CGSize(width: size.width * scale, height: size.height * scale), CGColorSpace(name: Self.colorSpace))
        addSubview(light)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    func play() {
        let link = displayLink(target: self, selector: #selector(step))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func step(_ link: CADisplayLink) {
        let first = began ?? link.targetTimestamp
        began = first
        let time = link.targetTimestamp - first
        guard time < WaveMoment.length else { return stop() }
        draw(WaveMoment(at: time))
    }

    private func draw(_ moment: WaveMoment) {
        blur?.alphaValue = 0.95 * moment.haze
        guard let target = metal.nextDrawable() else { return }
        let uniforms = WaveRenderer.Uniforms(size: bounds.size, source: source, scale: metal.contentsScale, moment: moment, hasBack: back != nil)
        guard let buffer = renderer.draw(uniforms, back: back, into: target.texture) else { return }
        buffer.present(target)
        buffer.commit()
        pictures += 1
    }
}
