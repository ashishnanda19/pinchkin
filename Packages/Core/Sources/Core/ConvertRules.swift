import Foundation
import UniformTypeIdentifiers

/// What can become what.
public enum ConvertRules {
    public enum Kind: Sendable { case picture, video }

    /// By its ending alone, so the file itself is not read.
    public static func kind(ofFile name: String) -> Kind? {
        guard let type = UTType(filenameExtension: (name as NSString).pathExtension) else { return nil }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        // Drawings such as SVG are no pictures made of pixels.
        return type.conforms(to: .image) && !type.conforms(to: .svg) ? .picture : nil
    }

    public static func isPDF(_ name: String) -> Bool { UTType(filenameExtension: (name as NSString).pathExtension)?.conforms(to: .pdf) == true }

    /// What it can become. Its own format is left out.
    public static func formats(forFile name: String) -> [ConvertFormat] {
        let ending = (name as NSString).pathExtension.lowercased()
        switch kind(ofFile: name) {
        case .picture: return ConvertFormat.pictures.filter { type(of: $0).tags[.filenameExtension]?.contains(ending) != true }
        case .video: return ending == "mp4" ? [] : [.mp4]
        case nil: return []
        }
    }

    public static func type(of format: ConvertFormat) -> UTType {
        switch format {
        case .png: .png
        case .jpg: .jpeg
        case .tiff: .tiff
        case .heic: .heic
        case .mp4: .mpeg4Movie
        }
    }

    public static func name(_ old: String, as format: ConvertFormat) -> String { (old as NSString).deletingPathExtension + "." + format.rawValue }
}
