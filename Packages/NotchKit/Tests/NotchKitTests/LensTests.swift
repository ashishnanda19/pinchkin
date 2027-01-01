import CoreGraphics
import DesignSystem
import Metal
import Testing
@testable import NotchKit

/// Runs the real shader on small invented pictures.
@MainActor
@Suite struct LensTests {
    private let size = CGSize(width: 372, height: 144)
    private var form: NotchForm { NotchForm(size: size, topRadius: 12, bottomRadius: 32) }

    /// Colours of the drawn picture as rows of BGRA bytes.
    private func draw(_ colour: (_ x: Int, _ y: Int) -> SIMD4<UInt8>) throws -> [[SIMD4<UInt8>]] {
        let renderer = try LensRenderer()
        let (w, h) = (Int(size.width), Int(size.height))
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: LensRenderer.pixelFormat, width: w, height: h, mipmapped: false)
        descriptor.usage = [.shaderRead, .renderTarget]
        descriptor.storageMode = .shared
        let source = try #require(renderer.device.makeTexture(descriptor: descriptor))
        let target = try #require(renderer.device.makeTexture(descriptor: descriptor))
        var pixels = (0..<w * h).map { colour($0 % w, $0 / w) }
        let region = MTLRegionMake2D(0, 0, w, h)
        source.replace(region: region, mipmapLevel: 0, withBytes: &pixels, bytesPerRow: w * 4)
        let commands = try #require(renderer.encode(source, uniforms: .init(view: size, form: form, scale: 1), into: target))
        commands.commit()
        commands.waitUntilCompleted()
        #expect(commands.error == nil)
        target.getBytes(&pixels, bytesPerRow: w * 4, from: region, mipmapLevel: 0)
        return (0..<h).map { Array(pixels[$0 * w..<($0 + 1) * w]) }
    }

    @Test func theMiddleStaysInPlace() throws {
        let white = SIMD4<UInt8>(repeating: 255)
        let picture = try draw { _, _ in white }
        let expected = Int((PanelGlass.lensBrightness * 255).rounded())
        #expect(abs(Int(picture[70][186].y) - expected) <= 1)
        // A line in the middle is still in the middle.
        let line = try draw { x, _ in abs(x - 186) <= 2 ? white : SIMD4(0, 0, 0, 255) }
        let brightest = line[60].indices.max { line[60][$0].y < line[60][$1].y }
        #expect(abs((brightest ?? 0) - 186) <= 2)
    }

    /// The edge shows what lies further inside: a band 40 to 60 pt above the bottom reappears at the bottom.
    @Test func theBottomEdgeBends() throws {
        let picture = try draw { _, y in (84..<104).contains(y) ? SIMD4(255, 255, 255, 255) : SIMD4(0, 0, 0, 255) }
        #expect((134..<144).contains { picture[$0][186].y > 150 })
        #expect(picture[122][186].y < 40)
    }

    /// Red and blue bend by different amounts, so a white line gets coloured edges near the rim.
    @Test func coloursSplitAtTheEdgeOnly() throws {
        let picture = try draw { _, y in y < 100 ? SIMD4(255, 255, 255, 255) : SIMD4(0, 0, 0, 255) }
        func split(_ rows: Range<Int>) -> Int { rows.map { abs(Int(picture[$0][186].x) - Int(picture[$0][186].z)) }.max() ?? 0 }
        #expect(split(130..<144) > 40)
        #expect(split(90..<110) <= 1)
    }
}
