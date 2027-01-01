import Core
import Foundation

/// Everything that can be set in the Transform window. Presets keep one of these.
struct TransformOptions: Codable, Equatable, Sendable {
    enum Measure: String, Codable, CaseIterable, Sendable { case quality, size }
    enum Paper: String, Codable, CaseIterable, Sendable { case picture, a4, letter }
    enum Naming: String, Codable, CaseIterable, Sendable { case number, replace, add }
    enum Place: String, Codable, CaseIterable, Sendable { case shelf, beside }

    var measure = Measure.quality
    var quality = 0.72
    /// The largest size of one file, in millions of bytes, as the Finder counts.
    var megabytes = 2.0
    /// nil keeps the format, or takes the smaller one for pictures without loss.
    var format: ConvertFormat?
    /// Pixels of the longer side. nil keeps it.
    var longest: Int?
    var cleans = false

    var target = ConvertFormat.jpg
    var side = 1600
    /// Quarter turns to the right.
    var turns = 1
    var flips = false
    var crops = false

    var paper = Paper.picture
    var pdfName = "Combined"
    var zipName = "Archive"

    var naming = Naming.number
    var base = "Photo"
    var find = ""
    var with = ""
    var addsInFront = false
    var added = ""

    var place = Place.shelf

    static let sides = [640, 1080, 1600, 2048, 3840]
    static let qualityRange = 0.2...1.0
    static let sizes: [Double] = [0.25, 0.5, 1, 2, 5, 10, 25]
}

struct TransformPreset: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var kind: TransformKind
    var options: TransformOptions
    /// Comes with the app and cannot be removed.
    var isBuiltIn = false

    static let builtIn: [Self] = {
        var web = TransformOptions(), mail = TransformOptions()
        (web.quality, web.longest, web.cleans) = (0.72, 2048, true)
        (mail.measure, mail.megabytes) = (.size, 10)
        return [
            Self(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "Web ready", kind: .compress, options: web, isBuiltIn: true),
            Self(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "Under 10 MB", kind: .compress, options: mail, isBuiltIn: true),
        ]
    }()
}

enum TransformNames {
    /// Without what the Finder does not allow in a name, and never hidden.
    static func safe(_ name: String, fallback: String) -> String {
        let text = name.replacing(/[\/:\x00-\x1F]/, with: "-").trimmingCharacters(in: .whitespacesAndNewlines).trimmingPrefix { $0 == "." }
        return text.isEmpty ? fallback : String(text.prefix(120))
    }

    /// The name of a result: what was done stands behind the old name, so both can lie side by side.
    static func result(of name: String, _ kind: TransformKind, ending: String) -> String {
        let stem = (name as NSString).deletingPathExtension
        let mark = switch kind {
        case .compress: " small"
        case .resize: " resized"
        case .cutout: " cutout"
        case .rotate: " turned"
        case .clean: " clean"
        case .convert, .pdf, .zip, .rename: ""
        }
        return stem + mark + (ending.isEmpty ? "" : "." + ending)
    }

    /// New names in the order of the files. The endings stay, and no two are the same.
    static func renamed(_ names: [String], _ options: TransformOptions) -> [String] {
        var used: Set<String> = []
        let digits = String(names.count).count
        return names.enumerated().map { index, name in
            let stem = (name as NSString).deletingPathExtension, ending = (name as NSString).pathExtension
            let new: String = switch options.naming {
            case .number: options.base.isEmpty ? stem : names.count == 1 ? options.base : options.base + " " + String(repeating: "0", count: digits - String(index + 1).count) + "\(index + 1)"
            case .replace: options.find.isEmpty ? stem : stem.replacingOccurrences(of: options.find, with: options.with, options: .caseInsensitive)
            case .add: options.addsInFront ? options.added + stem : stem + options.added
            }
            return free(safe(new, fallback: stem), ending: ending) { used.insert($0.lowercased()).inserted }
        }
    }

    /// Adds a number until `isFree` says yes.
    static func free(_ stem: String, ending: String, isFree: (String) -> Bool) -> String {
        let tail = ending.isEmpty ? "" : "." + ending
        var name = stem + tail, count = 2
        while !isFree(name) { (name, count) = ("\(stem) \(count)\(tail)", count + 1) }
        return name
    }
}
