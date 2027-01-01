import AVFoundation
import Core
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PDFKit
import Testing
import UniformTypeIdentifiers
@testable import Transforms

/// A folder with pictures like those of a phone: noisy, turned, and full of notes.
private final class Bench {
    let root = FileManager.default.temporaryDirectory.appending(path: "transform-test-\(UUID().uuidString)")
    init() throws { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: root) }

    var out: URL { root.appending(path: "out-\(UUID().uuidString)") }

    static func image(_ width: Int, _ height: Int, clear: Bool = false, draw: ((CGContext) -> Void)? = nil) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        if !clear {
            var state: UInt64 = 7
            for x in stride(from: 0, to: width, by: 4) {
                for y in stride(from: 0, to: height, by: 4) {
                    state = state &* 6364136223846793005 &+ 1442695040888963407
                    context.setFillColor(red: Double(state >> 56) / 255, green: Double(x) / Double(width), blue: Double(y) / Double(height), alpha: 1)
                    context.fill(CGRect(x: x, y: y, width: 4, height: 4))
                }
            }
        }
        draw?(context)
        return context.makeImage()!
    }

    func picture(_ name: String, _ image: CGImage, _ type: UTType, orientation: Int = 1, notes: Bool = true) throws -> TransformPiece {
        let url = root.appending(path: name), output = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        var known: [CFString: Any] = [kCGImagePropertyOrientation: orientation, kCGImageDestinationLossyCompressionQuality: 0.98]
        if notes {
            known[kCGImagePropertyGPSDictionary] = [kCGImagePropertyGPSLatitude: 48.1, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: 11.5, kCGImagePropertyGPSLongitudeRef: "E"] as [CFString: Any]
            known[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifDateTimeOriginal: "2026:05:01 10:00:00"]
            known[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFMake: "Camera", kCGImagePropertyTIFFModel: "Model"]
        }
        CGImageDestinationAddImage(output, image, known as CFDictionary)
        #expect(CGImageDestinationFinalize(output))
        return TransformPiece(id: UUID(), name: name, url: url)
    }

    func run(_ kind: TransformKind, _ pieces: [TransformPiece], _ change: (inout TransformOptions) -> Void = { _ in }) async throws -> [TransformOutcome] {
        var options = TransformOptions()
        change(&options)
        return try await TransformEngine.run(kind, options, on: pieces, in: out) { _ in }
    }
}

private func properties(_ url: URL) -> [CFString: Any] {
    CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] } ?? [:]
}

private func size(_ url: URL) -> [Int] { [kCGImagePropertyPixelWidth, kCGImagePropertyPixelHeight].map { properties(url)[$0] as? Int ?? 0 } }

private func made(_ outcome: TransformOutcome?) throws -> URL {
    guard case .made(let url) = outcome?.state else {
        Issue.record("nothing was made: \(outcome.map { "\($0.state)" } ?? "no outcome")")
        throw CocoaError(.fileNoSuchFile)
    }
    return url
}

/// Red, green and blue at a place from the top left.
private func colour(_ url: URL, _ x: Int, _ y: Int) -> [Int] {
    let image = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(url as CFURL, nil)!, 0, nil)!
    var pixel = [UInt8](repeating: 0, count: 4)
    let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
    return pixel.map(Int.init)
}

@Suite struct PictureTests {
    @Test func compressesByQualityAndLeavesTheOriginal() async throws {
        let bench = try Bench(), photo = try bench.picture("Coast.JPG", Bench.image(1200, 800), .jpeg), before = try Data(contentsOf: photo.url)
        let high = try await bench.run(.compress, [photo]) { $0.quality = 0.9 }, low = try await bench.run(.compress, [photo]) { $0.quality = 0.3 }
        #expect(try made(low.first).lastPathComponent == "Coast small.JPG")
        #expect(low[0].after < high[0].after && high[0].after < high[0].before && low[0].before == before.count)
        #expect(try Data(contentsOf: photo.url) == before)
        // The date stays, unless someone wants it gone.
        #expect((properties(try made(low.first))[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal] != nil)
        #expect(PictureFile.isWithoutNotes(try made(try await bench.run(.compress, [photo]) { $0.cleans = true }.first)))
    }

    @Test(arguments: [UTType.jpeg, .png, .heic]) func staysBelowASize(type: UTType) async throws {
        let bench = try Bench(), photo = try bench.picture("Photo." + type.preferredFilenameExtension!, Bench.image(1600, 1200), type)
        for limit in [0.3, 0.05] {
            let result = try await bench.run(.compress, [photo]) { ($0.measure, $0.megabytes) = (.size, limit) }
            #expect(result[0].after > 0 && result[0].after <= Int(limit * 1_000_000), "\(type) under \(limit): \(result[0])")
        }
    }

    @Test func picksAFormatThatFits() async throws {
        let bench = try Bench(), solid = try bench.picture("Screen.png", Bench.image(400, 300), .png), clear = try bench.picture("Logo.png", Bench.image(400, 300) { $0.clear(CGRect(x: 50, y: 50, width: 60, height: 60)) }, .png)
        let results = try await bench.run(.compress, [solid, clear]) { $0.quality = 0.25 }
        #expect(try results.map { try made($0).pathExtension } == ["jpg", "heic"])
        #expect(try PictureFile(try made(results[1]), longest: nil).isClear)
    }

    @Test func aSmallPictureIsNotMadeLarger() async throws {
        let bench = try Bench(), flat = Bench.image(600, 400, clear: true) { $0.setFillColor(CGColor(gray: 0.5, alpha: 1)); $0.fill(CGRect(x: 0, y: 0, width: 600, height: 400)) }
        let url = bench.root.appending(path: "a.jpg"), output = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(output, flat, [kCGImageDestinationLossyCompressionQuality: 0.05] as CFDictionary)
        CGImageDestinationFinalize(output)
        #expect(try await bench.run(.compress, [TransformPiece(id: UUID(), name: "a.jpg", url: url)]) { $0.quality = 1 }[0].state == .asSmallAsItGets)
    }

    @Test func resizesATurnedPictureUpright() async throws {
        // Saved lying down, with the note to turn it by a quarter: seen, it is 800 wide and 1200 high.
        let bench = try Bench(), photo = try bench.picture("Tower.jpg", Bench.image(1200, 800), .jpeg, orientation: 6)
        let result = try made(try await bench.run(.resize, [photo]) { $0.side = 600 }.first)
        #expect(size(result) == [400, 600] && properties(result)[kCGImagePropertyOrientation] as? Int ?? 1 == 1)
        #expect(result.lastPathComponent == "Tower resized.jpg")
        // Never larger than it was.
        #expect(size(try made(try await bench.run(.resize, [photo]) { $0.side = 3840 }.first)) == [800, 1200])
    }

    @Test func turnsAndMirrors() async throws {
        // Red in the corner at the top left.
        let bench = try Bench(), image = Bench.image(300, 200, clear: true) {
            $0.setFillColor(CGColor(gray: 1, alpha: 1)); $0.fill(CGRect(x: 0, y: 0, width: 300, height: 200))
            $0.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); $0.fill(CGRect(x: 0, y: 140, width: 60, height: 60))
        }
        let piece = try bench.picture("Corner.png", image, .png)
        func isRed(_ url: URL, _ x: Int, _ y: Int) -> Bool { let c = colour(url, x, y); return c[0] > 200 && c[1] < 60 }
        let right = try made(try await bench.run(.rotate, [piece]) { $0.turns = 1 }.first)
        #expect(size(right) == [200, 300] && isRed(right, 180, 20) && !isRed(right, 20, 20))
        let round = try made(try await bench.run(.rotate, [piece]) { $0.turns = 2 }.first)
        #expect(size(round) == [300, 200] && isRed(round, 280, 180))
        let mirrored = try made(try await bench.run(.rotate, [piece]) { ($0.turns, $0.flips) = (0, true) }.first)
        #expect(isRed(mirrored, 280, 20) && !isRed(mirrored, 20, 20))
    }

    @Test(arguments: [UTType.jpeg, .heic, .png, .tiff], [1, 6]) func takesNotesAway(type: UTType, orientation: Int) async throws {
        let bench = try Bench(), photo = try bench.picture("Secret." + type.preferredFilenameExtension!, Bench.image(400, 300), type, orientation: orientation)
        #expect(!PictureFile.isWithoutNotes(photo.url))
        let result = try made(try await bench.run(.clean, [photo]).first)
        #expect(PictureFile.isWithoutNotes(result))
        let seen = properties(result)[kCGImagePropertyOrientation] as? Int ?? 1 == 6 ? size(result).reversed() : size(result)
        #expect(seen == (orientation == 6 ? [300, 400] : [400, 300]))
    }

    @Test(arguments: ConvertFormat.pictures) func convertsTo(format: ConvertFormat) async throws {
        let bench = try Bench(), photo = try bench.picture("Photo.jpg", Bench.image(400, 300), .jpeg)
        let result = try made(try await bench.run(.convert, [photo]) { $0.target = format }.first)
        #expect(result.lastPathComponent == "Photo." + format.rawValue || format == .jpg || result.pathExtension == "tiff")
        #expect(CGImageSourceGetType(CGImageSourceCreateWithURL(result as CFURL, nil)!) as String? == ConvertRules.type(of: format).identifier)
    }

    @Test func sayswhatCannotBeDone() async throws {
        let bench = try Bench(), broken = bench.root.appending(path: "broken.jpg"), good = try bench.picture("good.jpg", Bench.image(300, 300), .jpeg)
        try Data("no picture".utf8).write(to: broken)
        let results = try await bench.run(.compress, [TransformPiece(id: UUID(), name: "broken.jpg", url: broken), good])
        #expect(results[0].state == .failed("This file cannot be read"))
        _ = try made(results[1])
    }

    @Test func cutsOutWhatStandsInFront() async throws {
        // A plain ground with one clear thing on it.
        let bench = try Bench(), image = Bench.image(800, 800, clear: true) {
            $0.setFillColor(CGColor(red: 0.85, green: 0.9, blue: 0.95, alpha: 1)); $0.fill(CGRect(x: 0, y: 0, width: 800, height: 800))
            $0.setFillColor(CGColor(red: 0.8, green: 0.15, blue: 0.1, alpha: 1)); $0.fillEllipse(in: CGRect(x: 220, y: 180, width: 360, height: 400))
            $0.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.15, alpha: 1)); $0.fill(CGRect(x: 385, y: 560, width: 30, height: 90))
        }
        let outcome = try await bench.run(.cutout, [try bench.picture("Apple.png", image, .png)])[0]
        let url = try made(outcome)
        #expect(url.lastPathComponent == "Apple cutout.png" && size(url) == [800, 800])
        #expect(colour(url, 20, 20)[3] == 0 && colour(url, 400, 420)[3] > 200)
    }
}

@Suite struct TogetherTests {
    @Test func combinesPicturesAndPages() async throws {
        let bench = try Bench(), wide = try bench.picture("Wide.jpg", Bench.image(1200, 600), .jpeg), turned = try bench.picture("Turned.jpg", Bench.image(1200, 600), .jpeg, orientation: 6)
        let first = try await bench.run(.pdf, [wide, turned]) { $0.pdfName = "Trip/2026" }
        let url = try made(first.first), file = try #require(PDFDocument(url: url))
        #expect(url.lastPathComponent == "Trip-2026.pdf" && file.pageCount == 2 && first[0].sources == [wide.id, turned.id])
        let sizes = (0..<2).map { file.page(at: $0)!.bounds(for: .mediaBox).size }
        #expect(sizes[0] == CGSize(width: 842, height: 421) && sizes[1] == CGSize(width: 421, height: 842))
        // Photos stay packed.
        #expect(first[0].after < 2 * first[0].before)
        let second = try made(try await bench.run(.pdf, [TransformPiece(id: UUID(), name: "Trip.pdf", url: url), wide]) { $0.paper = .a4 }.first)
        #expect(PDFDocument(url: second)?.pageCount == 3 && PDFDocument(url: second)?.page(at: 2)?.bounds(for: .mediaBox).size == CGSize(width: 842, height: 595))
    }

    @Test func packsFilesWithTheSameName() async throws {
        let bench = try Bench(), one = bench.root.appending(path: "one"), two = bench.root.appending(path: "two")
        for (folder, text) in [(one, "first"), (two, "second")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: folder.appending(path: "Note.txt"))
        }
        let pieces = [one, two].map { TransformPiece(id: UUID(), name: "Note.txt", url: $0.appending(path: "Note.txt")) } + [TransformPiece(id: UUID(), name: "one", url: one)]
        let archive = try made(try await bench.run(.zip, pieces) { $0.zipName = "Notes" }.first), target = bench.root.appending(path: "unpacked")
        #expect(archive.lastPathComponent == "Notes.zip")
        let unzip = Process()
        (unzip.executableURL, unzip.arguments) = (URL(filePath: "/usr/bin/unzip"), ["-q", archive.path, "-d", target.path])
        try unzip.run()
        unzip.waitUntilExit()
        #expect(unzip.terminationStatus == 0)
        #expect(try ["Note.txt", "Note 2.txt", "one/Note.txt"].map { try String(contentsOf: target.appending(path: $0), encoding: .utf8) } == ["first", "second", "first"])
    }

    @Test func givesNames() {
        var options = TransformOptions()
        options.base = "Trip"
        #expect(TransformNames.renamed(["a.jpg", "b.PNG"], options) == ["Trip 1.jpg", "Trip 2.PNG"])
        #expect(TransformNames.renamed((0..<10).map { "\($0).jpg" }, options).first == "Trip 01.jpg")
        (options.naming, options.find, options.with) = (.replace, "img_", "")
        #expect(TransformNames.renamed(["IMG_1.jpg", "other.jpg", "img_1.jpg", "IMG_.jpg"], options) == ["1.jpg", "other.jpg", "1 2.jpg", "IMG_.jpg"])
        (options.naming, options.added, options.addsInFront) = (.add, "a/b ", true)
        #expect(TransformNames.renamed(["x"], options) == ["a-b x"])
    }
}

@Suite struct VideoAndReadingTests {
    /// Two seconds of moving colour, with a place in its notes.
    private func film(_ bench: Bench) async throws -> TransformPiece {
        let url = bench.root.appending(path: "Clip.mov"), writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 1280, AVVideoHeightKey: 720, AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 60_000_000]] as [String: Any])
        let frames = writer.inputPixelBufferReceiver(for: input, pixelBufferAttributes: nil)
        let place = AVMutableMetadataItem()
        (place.identifier, place.value) = (.quickTimeMetadataLocationISO6709, "+48.1000+011.5000/" as NSString)
        writer.metadata = [place]
        try writer.start()
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<60 {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 1280, 720, kCVPixelFormatType_32BGRA, nil, &buffer)
            let pixels = try #require(buffer)
            CVPixelBufferLockBaseAddress(pixels, [])
            let bytes = CVPixelBufferGetBaseAddress(pixels)!.assumingMemoryBound(to: UInt32.self), count = CVPixelBufferGetBytesPerRow(pixels) / 4 * 720
            var state = UInt32(frame + 1)
            for index in 0..<count { state = state &* 1664525 &+ 1013904223; bytes[index] = state | 0xFF000000 }
            CVPixelBufferUnlockBaseAddress(pixels, [])
            // Made above and used nowhere else.
            nonisolated(unsafe) let done = pixels
            try await frames.append(CVReadOnlyPixelBuffer(unsafeBuffer: done), with: CMTime(value: CMTimeValue(frame), timescale: 30))
        }
        frames.finish()
        await writer.finishWriting()
        return TransformPiece(id: UUID(), name: "Clip.mov", url: url)
    }

    @Test func filmsGetSmallerAndLoseTheirPlace() async throws {
        let bench = try Bench(), clip = try await film(bench)
        func places(_ url: URL) async throws -> Int { try await AVURLAsset(url: url).load(.metadata).count { $0.commonKey == .commonKeyLocation || $0.identifier == .quickTimeMetadataLocationISO6709 } }
        #expect(try await places(clip.url) > 0)
        #expect(try await places(try made(try await bench.run(.clean, [clip]).first)) == 0)
        let small = try await bench.run(.compress, [clip]) { $0.quality = 0.4 }
        #expect(small[0].after < small[0].before, "\(small[0])")
        #expect(try made(small[0]).lastPathComponent == "Clip small.mp4")
    }

    private static var sign: CGImage {
        Bench.image(900, 300, clear: true) {
            $0.setFillColor(CGColor(gray: 1, alpha: 1)); $0.fill(CGRect(x: 0, y: 0, width: 900, height: 300))
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Platform nine", attributes: [.init(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 90, nil), .init(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)]))
            $0.textPosition = CGPoint(x: 60, y: 110)
            CTLineDraw(line, $0)
        }
    }

    /// Recognising text fails with "unknownError" on the virtual Macs of GitHub, so it is only tested on real ones.
    private static var isVirtual: Bool {
        var found: Int32 = 0, size = MemoryLayout<Int32>.size
        return sysctlbyname("kern.hv_vmm_present", &found, &size, nil, 0) == 0 && found != 0
    }

    @Test(.disabled(if: isVirtual, "Vision cannot read text on a virtual Mac")) func readsText() async throws {
        let bench = try Bench()
        #expect(try await PictureReader.text(in: try bench.picture("Sign.png", Self.sign, .png).url) == "Platform nine")
    }

    @Test func readsCodes() async throws {
        let bench = try Bench()
        let filter = try #require(CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": Data("https://example.com/ticket".utf8)]))
        let code = try #require(CIContext().createCGImage(filter.outputImage!.transformed(by: .init(scaleX: 12, y: 12)), from: filter.outputImage!.extent.applying(.init(scaleX: 12, y: 12))))
        let page = Bench.image(600, 600, clear: true) { $0.setFillColor(CGColor(gray: 1, alpha: 1)); $0.fill(CGRect(x: 0, y: 0, width: 600, height: 600)); $0.draw(code, in: CGRect(x: 100, y: 100, width: 400, height: 400)) }
        #expect(try await PictureReader.code(in: try bench.picture("Code.png", page, .png).url) == "https://example.com/ticket")
        #expect(try await PictureReader.code(in: try bench.picture("None.png", Self.sign, .png).url) == nil)
    }
}
