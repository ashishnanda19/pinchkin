import CoreGraphics
import DesignSystem

/// The colours of the covers seen since the app was opened, so a song that comes back has them at once.
struct ColorMemory {
    static let limit = 500
    private var known: [String: StageColors] = [:]

    subscript(id: String?) -> StageColors? {
        get { id.flatMap { known[$0] } }
        set {
            guard let id else { return }
            // Picking them again takes a moment only, so nothing cleverer is needed.
            if known.count >= Self.limit, known[id] == nil { known.removeAll() }
            known[id] = newValue
        }
    }
}

/// Three colours that stand for a cover, for the light and the background.
struct StageColors: Equatable, Sendable {
    var first, second, third: SIMD3<Float>

    static let dusk = StageColors(first: vector(Palette.primary), second: vector(Palette.warm), third: vector(Palette.primary) * 0.6 + vector(Palette.warm) * 0.4)

    func mixed(with other: StageColors, _ amount: Float) -> StageColors {
        func mix(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> { a + (b - a) * amount }
        return StageColors(first: mix(first, other.first), second: mix(second, other.second), third: mix(third, other.third))
    }

    private static func vector(_ c: RGB) -> SIMD3<Float> { SIMD3(Float(c.red), Float(c.green), Float(c.blue)) }

    /// Shrinks the cover, leaves out near black and near white, and groups the rest into three colours.
    @concurrent
    static func extracted(from image: CGImage) async -> StageColors { pick(from: image) }

    static func pick(from image: CGImage) -> StageColors {
        let side = 64
        var raw = [UInt8](repeating: 0, count: side * side * 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: &raw, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return .dusk }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        let pixels = stride(from: 0, to: raw.count, by: 4)
            .map { SIMD3(Float(raw[$0]), Float(raw[$0 + 1]), Float(raw[$0 + 2])) / 255 }
            .filter { let light = $0.sum() / 3; return light > 0.1 && light < 0.93 }
        guard pixels.count > side else { return .dusk }

        // Start from colours that are far apart, so the same cover always gives the same result.
        func distance(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { let d = a - b; return (d * d).sum() }
        var centres = [pixels.reduce(.zero, +) / Float(pixels.count)]
        while centres.count < 3 {
            let far = pixels.max { a, b in centres.map { distance(a, $0) }.min()! < centres.map { distance(b, $0) }.min()! }
            centres.append(far ?? centres[0])
        }
        var sizes = [0, 0, 0]
        for _ in 0..<8 {
            var sums = [SIMD3<Float>](repeating: .zero, count: 3)
            sizes = [0, 0, 0]
            for pixel in pixels {
                let nearest = (0..<3).min { distance(pixel, centres[$0]) < distance(pixel, centres[$1]) }!
                sums[nearest] += pixel
                sizes[nearest] += 1
            }
            for i in 0..<3 where sizes[i] > 0 { centres[i] = sums[i] / Float(sizes[i]) }
        }
        let order = (0..<3).sorted { sizes[$0] > sizes[$1] }.map { centres[$0] }
        return StageColors(first: order[0], second: order[1], third: order[2])
    }
}
