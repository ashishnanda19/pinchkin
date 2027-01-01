import CoreGraphics
import DesignSystem
import Foundation

/// The light as a seamless loop of small pictures, calculated once in the background.
/// Redrawing a SwiftUI `MeshGradient` 30 times a second cost 14% CPU at any size.
enum PrismFrames {
    /// Core Animation blends between frames, so the light needs few of them.
    static let framesPerSecond = 12.0
    static let loop: TimeInterval = 9
    static let count = Int(loop * framesPerSecond)
    /// The light is soft, so a third of the width and half of the height are enough.
    static let width = 124
    static let height = 32

    /// Top to bottom. The outer bands are transparent so the light has no hard edge.
    private static let spectrum: [(color: RGB, alpha: Double)] = [
        (RGB(hex: 0xFF5A36), 0), (RGB(hex: 0xFF6A2B), 0.75), (RGB(hex: 0xFFC04A), 0.95), (RGB(hex: 0xFFF6DC), 1),
        (RGB(hex: 0x7DE8A8), 0.85), (RGB(hex: 0x3D9BFF), 0.95), (RGB(hex: 0x5B5BFF), 0),
    ]
    /// Distance of each band from the middle of the wave.
    private static let offsets: [Double] = [-1.15, -0.45, -0.2, 0, 0.25, 0.5, 1.2]

    /// Calculated on first use, off the main actor, and shared by every panel.
    static let shared = Task.detached(priority: .utility) { (0..<count).compactMap(image(at:)) }

    /// Heights of the bands at `x` (0 to 1), from 0 at the top to 1 at the bottom.
    static func bands(x: Double, time: TimeInterval) -> [Double] {
        // Whole turns per loop, so the last frame runs into the first.
        let turn = 2 * .pi * time / loop
        let crest = 0.18 * sin(x * 4.2 + 2 * turn + 0.6) + 0.07 * sin(x * 7.5 - turn)
        // The colours spread apart and close up along the band, like dispersion in glass.
        let spread = 0.2 + 0.07 * sin(x * 3.1 - 2 * turn + 1) + 0.06 * x
        return offsets.map { 0.5 - crest + $0 * spread }
    }

    /// Fades out towards both ends and is brightest left of centre.
    static func brightness(x: Double) -> Double {
        smooth(x / 0.36) * smooth((1 - x) / 0.52)
    }

    /// Fades out towards the top and bottom of the picture, so a wide swing of the wave never ends in a straight cut.
    static func edgeFade(y: Double) -> Double {
        smooth(y / 0.22) * smooth((1 - y) / 0.22)
    }

    static func image(at frame: Int) -> CGImage? {
        let time = Double(frame) / framesPerSecond
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for column in 0..<width {
            let x = (Double(column) + 0.5) / Double(width)
            let edges = bands(x: x, time: time), along = brightness(x: x)
            for row in 0..<height {
                let y = (Double(row) + 0.5) / Double(height)
                let light = along * edgeFade(y: y)
                guard let next = edges.firstIndex(where: { $0 > y }), next > 0 else { continue }
                let mix = smooth((y - edges[next - 1]) / (edges[next] - edges[next - 1]))
                let (a, b) = (spectrum[next - 1], spectrum[next])
                func premultiplied(_ part: KeyPath<RGB, Double>) -> UInt8 {
                    let value = a.color[keyPath: part] * a.alpha * (1 - mix) + b.color[keyPath: part] * b.alpha * mix
                    return UInt8((value * light * 255).rounded())
                }
                let i = (row * width + column) * 4
                pixels[i] = premultiplied(\.red)
                pixels[i + 1] = premultiplied(\.green)
                pixels[i + 2] = premultiplied(\.blue)
                pixels[i + 3] = UInt8(((a.alpha * (1 - mix) + b.alpha * mix) * light * 255).rounded(.up))
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let data = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private static func smooth(_ value: Double) -> Double {
        let t = min(max(value, 0), 1)
        return t * t * (3 - 2 * t)
    }
}
