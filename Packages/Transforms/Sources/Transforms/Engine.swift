import AVFoundation
import Core
import CoreImage
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

/// What came of one file, or of all together for a PDF and an archive.
struct TransformOutcome: Equatable, Sendable {
    enum State: Equatable, Sendable {
        case made(URL)
        /// It cannot get any smaller, so nothing was made.
        case asSmallAsItGets
        case failed(String)
    }

    let sources: [UUID]
    let name: String
    let before: Int
    var after = 0
    var state: State
}

struct TransformPiece: Equatable, Sendable {
    let id: UUID
    let name: String
    let url: URL
}

/// Does the work in a folder of its own. It reads the originals and never changes them.
enum TransformEngine {
    /// Two at a time: pictures of a phone take a few hundred megabytes each while they are open.
    private static let atOnce = 2

    @concurrent
    static func run(_ kind: TransformKind, _ options: TransformOptions, on pieces: [TransformPiece], in folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> [TransformOutcome] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        switch kind {
        case .pdf: return [try together(pieces, name: TransformNames.safe(options.pdfName, fallback: "Combined") + ".pdf", in: folder) { try pdf(of: pieces, options.paper, to: $0, progress: progress) }]
        case .zip: return [try together(pieces, name: TransformNames.safe(options.zipName, fallback: "Archive") + ".zip", in: folder) { try zip(pieces, to: $0, in: folder) }]
        case .rename: return []
        default: break
        }
        return try await withThrowingTaskGroup(of: (Int, TransformOutcome).self) { group in
            var next = 0, results: [(Int, TransformOutcome)] = []
            func start() {
                guard next < pieces.count else { return }
                let (index, piece) = (next, pieces[next])
                // Each in a folder of its own, because two files may have the same name.
                let home = folder.appending(path: "\(index)")
                group.addTask { (index, await single(kind, options, piece, in: home) { part in if pieces.count == 1 { progress(part) } }) }
                next += 1
            }
            for _ in 0..<atOnce { start() }
            while let result = try await group.next() {
                try Task.checkCancellation()
                results.append(result)
                progress(Double(results.count) / Double(pieces.count))
                start()
            }
            return results.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    private static func together(_ pieces: [TransformPiece], name: String, in folder: URL, _ make: (URL) throws -> Void) throws -> TransformOutcome {
        let target = folder.appending(path: name), before = pieces.reduce(0) { $0 + size($1.url) }
        do {
            try make(target)
            return TransformOutcome(sources: pieces.map(\.id), name: name, before: before, after: size(target), state: .made(target))
        } catch is CancellationError { throw CancellationError() } catch {
            return TransformOutcome(sources: pieces.map(\.id), name: name, before: before, state: .failed(text(for: error)))
        }
    }

    private static func single(_ kind: TransformKind, _ options: TransformOptions, _ piece: TransformPiece, in folder: URL, progress: @escaping @Sendable (Double) -> Void) async -> TransformOutcome {
        var outcome = TransformOutcome(sources: [piece.id], name: piece.name, before: size(piece.url), state: .failed("This did not work"))
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let made = ConvertRules.kind(ofFile: piece.name) == .video ? try await video(kind, options, piece, in: folder, progress: progress) : try await picture(kind, options, piece, in: folder)
            outcome.after = size(made)
            outcome.state = kind == .compress && outcome.after >= outcome.before && options.longest == nil && options.format == nil ? .asSmallAsItGets : .made(made)
        } catch {
            if !Task.isCancelled { Log.tools.error("a file could not be transformed: \((error as NSError).code)") }
            outcome.state = .failed(text(for: error))
        }
        return outcome
    }

    private static func text(for error: any Error) -> String {
        switch error as? TransformError {
        case .nothingInFront: "No subject stands out"
        case .moving: "Animated pictures stay as they are"
        case .tooSmall: "It cannot get that small"
        case nil: switch error as? ConvertError {
            case .unreadable: "This file cannot be read"
            case .unsupported: "This is not possible with this file"
            default: "This did not work"
            }
        }
    }

    /// Of a folder, all that is in it.
    static func size(_ url: URL) -> Int {
        guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { return (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int ?? 0 }
        var sum = 0
        for case let file as URL in FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) ?? .init() { sum += (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0 }
        return sum
    }

    // MARK: Pictures

    private static func picture(_ kind: TransformKind, _ options: TransformOptions, _ piece: TransformPiece, in folder: URL) async throws -> URL {
        func target(_ type: UTType) -> URL {
            let old = (piece.name as NSString).pathExtension
            // "JPG" stays "JPG".
            let ending = type.tags[.filenameExtension]?.contains(old.lowercased()) == true ? old : type == .jpeg ? "jpg" : type.preferredFilenameExtension ?? old
            return folder.appending(path: TransformNames.result(of: piece.name, kind, ending: ending))
        }
        if kind == .clean, let source = CGImageSourceCreateWithURL(piece.url as CFURL, nil), let type = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }), CGImageSourceGetCount(source) == 1 {
            // Takes only the notes away and leaves every pixel as it is.
            let url = target(type)
            if PictureFile.copyWithoutNotes(source, type: type, to: url) { return url }
        }
        let shot = try PictureFile(piece.url, longest: kind == .resize ? options.side : kind == .compress ? options.longest : nil)
        switch kind {
        case .compress:
            let type = options.format.map(ConvertRules.type(of:)) ?? ([.jpeg, .heic].contains(shot.type) ? shot.type : shot.isClear ? .heic : .jpeg)
            let data = options.measure == .quality ? try shot.encoded(as: type, quality: options.quality, keepsNotes: !options.cleans) : try shot.encoded(as: type, under: Int(options.megabytes * 1_000_000), keepsNotes: !options.cleans)
            let url = target(type)
            try data.write(to: url)
            return url
        case .convert:
            let type = ConvertRules.type(of: options.target == .mp4 ? .jpg : options.target), url = target(type)
            try shot.encoded(as: type, quality: 0.9, keepsNotes: true).write(to: url)
            return url
        case .resize, .clean:
            let type = shot.writableType, url = target(type)
            try shot.encoded(as: type, quality: 0.9, keepsNotes: kind != .clean).write(to: url)
            return url
        case .rotate:
            guard let turned = PictureFile.turned(shot.image, quarters: options.turns, flips: options.flips) else { throw ConvertError.unwritable }
            let type = shot.writableType, url = target(type)
            try shot.with(turned).encoded(as: type, quality: 0.95, keepsNotes: true).write(to: url)
            return url
        case .cutout:
            let url = target(.png)
            try shot.with(try await PictureFile.cutout(shot.image, crops: options.crops)).encoded(as: .png, quality: 1, keepsNotes: false).write(to: url)
            return url
        case .pdf, .zip, .rename: throw ConvertError.unsupported
        }
    }

    // MARK: Videos

    private static func video(_ kind: TransformKind, _ options: TransformOptions, _ piece: TransformPiece, in folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let target = folder.appending(path: TransformNames.result(of: piece.name, kind, ending: "mp4"))
        switch kind {
        case .convert: try await Converter.video(piece.url, to: target, progress: progress)
        case .clean: try await Converter.cleanVideo(piece.url, to: target, progress: progress)
        case .compress:
            let preset = options.measure == .size || options.quality >= 0.8 ? AVAssetExportPresetHEVCHighestQuality : options.quality >= 0.5 ? AVAssetExportPresetHEVC1920x1080 : AVAssetExportPreset1280x720
            try await Converter.smallerVideo(piece.url, to: target, preset: preset, limit: options.measure == .size ? Int64(options.megabytes * 1_000_000) : nil, progress: progress)
        default: throw ConvertError.unsupported
        }
        return target
    }

    // MARK: PDF and archive

    private static func pdf(of pieces: [TransformPiece], _ paper: TransformOptions.Paper, to target: URL, progress: (Double) -> Void) throws {
        let whole = PDFDocument()
        for (index, piece) in pieces.enumerated() {
            try Task.checkCancellation()
            let part: PDFDocument? = ConvertRules.isPDF(piece.name) ? PDFDocument(url: piece.url) : PDFDocument(data: try PictureFile(piece.url, longest: nil).page(paper))
            guard let part, !part.isLocked else { throw ConvertError.unreadable }
            for number in 0..<part.pageCount { if let page = part.page(at: number)?.copy() as? PDFPage { whole.insert(page, at: whole.pageCount) } }
            progress(Double(index + 1) / Double(pieces.count))
        }
        guard whole.pageCount > 0, whole.write(to: target) else { throw ConvertError.unwritable }
    }

    /// Copies of the files go through Apple's own tool, which the Finder's archives come from too.
    private static func zip(_ pieces: [TransformPiece], to target: URL, in folder: URL) throws {
        let staging = folder.appending(path: "contents")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        try copy(pieces, into: staging)
        try Task.checkCancellation()
        let ditto = Process()
        ditto.executableURL = URL(filePath: "/usr/bin/ditto")
        ditto.arguments = ["-c", "-k", "--sequesterRsrc", staging.path, target.path]
        (ditto.standardOutput, ditto.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { throw ConvertError.unwritable }
    }

    static func copy(_ pieces: [TransformPiece], into folder: URL) throws {
        var used: Set<String> = []
        for piece in pieces {
            try Task.checkCancellation()
            let name = TransformNames.free((piece.name as NSString).deletingPathExtension, ending: (piece.name as NSString).pathExtension) { used.insert($0.lowercased()).inserted }
            try FileManager.default.copyItem(at: piece.url, to: folder.appending(path: name))
        }
    }
}

enum TransformError: Error { case nothingInFront, moving, tooSmall }
