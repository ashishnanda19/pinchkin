import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// One picture, upright and in memory, with its notes: the date, the place, the camera.
struct PictureFile {
    var image: CGImage
    let type: UTType
    private let notes: [CFString: Any]
    /// True if something can be seen through it. Screenshots say that they have transparency, and have none.
    let isClear: Bool

    init(_ url: URL, longest: Int?) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0,
              let type = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }) else { throw ConvertError.unreadable }
        guard type != .gif || CGImageSourceGetCount(source) == 1 else { throw TransformError.moving }
        let first = CGImageSourceGetPrimaryImageIndex(source), known = CGImageSourceCopyPropertiesAtIndex(source, first, nil) as? [CFString: Any] ?? [:]
        let side = max(known[kCGImagePropertyPixelWidth] as? Int ?? 0, known[kCGImagePropertyPixelHeight] as? Int ?? 0)
        let limit = min(longest ?? .max, side), isUpright = (known[kCGImagePropertyOrientation] as? Int ?? 1) == 1
        let image: CGImage? = isUpright && limit >= side ? CGImageSourceCreateImageAtIndex(source, first, nil) : CGImageSourceCreateThumbnailAtIndex(source, first, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: limit,
        ] as [CFString: Any] as CFDictionary)
        guard let image else { throw ConvertError.unreadable }
        (self.image, self.type) = (image, type)
        var notes = known.filter { [kCGImagePropertyExifDictionary, kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary, kCGImagePropertyTIFFDictionary].contains($0.key) }
        // The pixels are upright now, so the note about turning them would turn them twice. The size may differ too.
        if var tiff = notes[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = nil
            notes[kCGImagePropertyTIFFDictionary] = tiff
        }
        if var exif = notes[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            (exif[kCGImagePropertyExifPixelXDimension], exif[kCGImagePropertyExifPixelYDimension]) = (nil, nil)
            notes[kCGImagePropertyExifDictionary] = exif
        }
        self.notes = notes
        isClear = Self.isClear(image)
    }

    private init(_ image: CGImage, _ type: UTType, _ notes: [CFString: Any]) { (self.image, self.type, self.notes, isClear) = (image, type, notes, Self.isClear(image)) }
    func with(_ new: CGImage) -> Self { Self(new, type, notes) }

    /// Its own format, or a common one if this Mac cannot write its own.
    var writableType: UTType { [.jpeg, .heic, .png, .tiff].contains(type) ? type : isClear ? .png : .jpeg }

    private static func isClear(_ image: CGImage) -> Bool {
        guard ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) else { return false }
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return true }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let data = context.data else { return true }
        // 250 forgives the rounding of a smoothed edge.
        return UnsafeRawBufferPointer(start: data, count: image.width * image.height).contains { $0 < 250 }
    }

    // MARK: Writing

    func encoded(as type: UTType, quality: Double, keepsNotes: Bool) throws -> Data {
        guard let drawn = type == .jpeg && image.alphaInfo != .none ? Converter.flatten(image) : image else { throw ConvertError.unwritable }
        return try Self.encode(drawn, as: type, quality: quality, notes: keepsNotes ? notes : [:])
    }

    /// Looks for the best quality below `limit`, and makes the picture smaller only if that alone does not do.
    func encoded(as type: UTType, under limit: Int, keepsNotes: Bool) throws -> Data {
        var now = self
        for _ in 0..<8 {
            try Task.checkCancellation()
            if type == .png || type == .tiff {
                let data = try now.encoded(as: type, quality: 1, keepsNotes: keepsNotes)
                if data.count <= limit { return data }
                try now.shrink(by: (Double(limit) / Double(data.count)).squareRoot())
                continue
            }
            let least = try now.encoded(as: type, quality: 0.3, keepsNotes: keepsNotes)
            if least.count <= limit {
                var best = least, low = 0.3, high = 0.95
                for _ in 0..<6 {
                    try Task.checkCancellation()
                    let middle = (low + high) / 2, data = try now.encoded(as: type, quality: middle, keepsNotes: keepsNotes)
                    if data.count <= limit { (best, low) = (data, middle) } else { high = middle }
                }
                return best
            }
            try now.shrink(by: (Double(limit) / Double(least.count)).squareRoot())
        }
        throw TransformError.tooSmall
    }

    private mutating func shrink(by factor: Double) throws {
        // A little more than calculated, or the last steps would take forever.
        let part = min(factor, 0.9) * 0.97, width = Int(Double(image.width) * part), height = Int(Double(image.height) * part)
        guard width > 8, height > 8, let small = Self.drawn(CGSize(width: width, height: height), like: image, { $0.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height)) }) else { throw TransformError.tooSmall }
        image = small
    }

    private static func encode(_ image: CGImage, as type: UTType, quality: Double, notes: [CFString: Any]) throws -> Data {
        let data = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { throw ConvertError.unwritable }
        CGImageDestinationAddImage(output, image, notes.merging([kCGImageDestinationLossyCompressionQuality: quality]) { $1 } as CFDictionary)
        guard CGImageDestinationFinalize(output) else { throw ConvertError.unwritable }
        return data as Data
    }

    /// False if ImageIO cannot do this for the format. Then the picture has to be written anew.
    static func copyWithoutNotes(_ source: CGImageSource, type: UTType, to url: URL) -> Bool {
        let known = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        // A turned picture needs its note to stay upright.
        guard (known?[kCGImagePropertyOrientation] as? Int ?? 1) == 1, let output = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { return false }
        let options = [kCGImageDestinationMetadata: CGImageMetadataCreateMutable(), kCGImageDestinationMergeMetadata: false] as [CFString: Any]
        guard CGImageDestinationCopyImageSource(output, source, options as CFDictionary, nil), isWithoutNotes(url) else {
            try? FileManager.default.removeItem(at: url)
            return false
        }
        return true
    }

    /// Looks at the result, because the formats differ in what they let go.
    static func isWithoutNotes(_ url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let known = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return false }
        let exif = known[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:], tiff = known[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        return known[kCGImagePropertyGPSDictionary] == nil && known[kCGImagePropertyIPTCDictionary] == nil && exif[kCGImagePropertyExifDateTimeOriginal] == nil && exif[kCGImagePropertyExifLensModel] == nil
            && exif[kCGImagePropertyExifUserComment] == nil && tiff[kCGImagePropertyTIFFMake] == nil && tiff[kCGImagePropertyTIFFModel] == nil && tiff[kCGImagePropertyTIFFArtist] == nil
    }

    // MARK: Changing

    static func drawn(_ size: CGSize, like image: CGImage, _ draw: (CGContext) -> Void) -> CGImage? {
        let space = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)
        let isSolid = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        guard let space, let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: (isSolid ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue) else { return nil }
        context.interpolationQuality = .high
        draw(context)
        return context.makeImage()
    }

    static func turned(_ image: CGImage, quarters: Int, flips: Bool) -> CGImage? {
        let quarters = ((quarters % 4) + 4) % 4, (width, height) = (CGFloat(image.width), CGFloat(image.height))
        let size = quarters.isMultiple(of: 2) ? CGSize(width: width, height: height) : CGSize(width: height, height: width)
        return drawn(size, like: image) { context in
            context.translateBy(x: size.width / 2, y: size.height / 2)
            if flips { context.scaleBy(x: -1, y: 1) }
            context.rotate(by: -CGFloat(quarters) * .pi / 2)
            context.draw(image, in: CGRect(x: -width / 2, y: -height / 2, width: width, height: height))
        }
    }

    /// Apple's own model finds what stands in front. Nothing leaves the Mac.
    static func cutout(_ image: CGImage, crops: Bool) async throws -> CGImage {
        let handler = ImageRequestHandler(image)
        guard let found = try await handler.perform(GenerateForegroundInstanceMaskRequest()), !found.allInstances.isEmpty else { throw TransformError.nothingInFront }
        let pixels = CIImage(cvPixelBuffer: try found.generateMaskedImage(for: found.allInstances, imageFrom: handler, croppedToInstancesExtent: crops))
        guard let made = CIContext().createCGImage(pixels, from: pixels.extent, format: .RGBA8, colorSpace: image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)) else { throw ConvertError.unwritable }
        return made
    }

    /// A page with the picture on it. Solid pictures go in as JPEG, so that photos do not grow to many times their size.
    func page(_ paper: TransformOptions.Paper) throws -> Data {
        var shown = image
        if !isClear, let provider = CGDataProvider(data: try encoded(as: .jpeg, quality: 0.88, keepsNotes: false) as CFData), let packed = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) { shown = packed }
        let (width, height) = (CGFloat(shown.width), CGFloat(shown.height)), data = NSMutableData()
        var sheet: CGRect, margin: CGFloat = 0
        switch paper {
        case .picture:
            let part = 842 / max(width, height)
            sheet = CGRect(x: 0, y: 0, width: width * part, height: height * part)
        case .a4, .letter:
            let size = paper == .a4 ? CGSize(width: 595, height: 842) : CGSize(width: 612, height: 792)
            // A wide picture gets a wide page.
            sheet = CGRect(origin: .zero, size: width > height ? CGSize(width: size.height, height: size.width) : size)
            margin = 28
        }
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &sheet, nil) else { throw ConvertError.unwritable }
        let room = sheet.insetBy(dx: margin, dy: margin), part = min(room.width / width, room.height / height)
        context.beginPDFPage(nil)
        context.draw(shown, in: CGRect(x: room.midX - width * part / 2, y: room.midY - height * part / 2, width: width * part, height: height * part))
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }
}
