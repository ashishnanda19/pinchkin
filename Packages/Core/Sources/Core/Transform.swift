import Foundation

/// What the Transform window can do with files.
public enum TransformKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case compress, convert, resize, cutout, rotate, clean, pdf, zip, rename
    public var id: Self { self }

    public var title: String {
        switch self {
        case .compress: "Compress"
        case .convert: "Convert"
        case .resize: "Resize"
        case .cutout: "Remove background"
        case .rotate: "Rotate"
        case .clean: "Remove metadata"
        case .pdf: "Combine into PDF"
        case .zip: "Zip"
        case .rename: "Rename"
        }
    }

    public var symbol: String {
        switch self {
        case .compress: "arrow.down.right.and.arrow.up.left"
        case .convert: "arrow.trianglehead.2.clockwise"
        case .resize: "arrow.up.left.and.arrow.down.right"
        case .cutout: "person.and.background.dotted"
        case .rotate: "rotate.right"
        case .clean: "eye.slash"
        case .pdf: "doc.on.doc"
        case .zip: "zipper.page"
        case .rename: "character.cursor.ibeam"
        }
    }

    /// By the ending of the name alone, so the file itself is not read.
    public func takes(file name: String) -> Bool {
        let kind = ConvertRules.kind(ofFile: name)
        return switch self {
        case .compress, .clean, .convert: kind != nil
        case .resize, .cutout, .rotate: kind == .picture
        case .pdf: kind == .picture || ConvertRules.isPDF(name)
        case .zip, .rename: true
        }
    }
}

public enum TransformCommand: Equatable, Sendable {
    /// Items of the shelf, and what to begin with. Without a kind the window chooses what fits.
    case open([UUID], TransformKind?)
    /// At once, with the options as they are, and the result on the shelf.
    case now([UUID], TransformKind)
    case close
}
