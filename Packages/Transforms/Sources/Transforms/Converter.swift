import AVFoundation
import Core
import CoreGraphics
import Foundation
import ImageIO

public enum ConvertError: Error, Equatable { case unreadable, unwritable, unsupported }

/// The work itself. It reads the original and never changes it.
public enum Converter {
    public static func picture(_ source: URL, to target: URL, as format: ConvertFormat) throws {
        guard let input = CGImageSourceCreateWithURL(source as CFURL, nil), CGImageSourceGetCount(input) > 0 else { throw ConvertError.unreadable }
        guard let output = CGImageDestinationCreateWithURL(target as CFURL, ConvertRules.type(of: format).identifier as CFString, 1, nil) else { throw ConvertError.unwritable }
        let first = CGImageSourceGetPrimaryImageIndex(input), known = CGImageSourceCopyPropertiesAtIndex(input, first, nil) as? [CFString: Any]
        let options = [kCGImageDestinationLossyCompressionQuality: 0.9] as [CFString: Any]
        if format == .jpg, known?[kCGImagePropertyHasAlpha] as? Bool == true {
            // JPEG knows no transparency. Without this it would become black.
            guard let image = CGImageSourceCreateImageAtIndex(input, first, nil), let flat = flatten(image) else { throw ConvertError.unreadable }
            CGImageDestinationAddImage(output, flat, options.merging([kCGImagePropertyOrientation: known?[kCGImagePropertyOrientation] ?? 1]) { $1 } as CFDictionary)
        } else {
            // Keeps the orientation, the colours and the date of the photo.
            CGImageDestinationAddImageFromSource(output, input, first, options as CFDictionary)
        }
        guard CGImageDestinationFinalize(output) else { throw ConvertError.unwritable }
    }

    static func flatten(_ image: CGImage) -> CGImage? {
        let space = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)
        guard let space, let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let all = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(all)
        context.draw(image, in: all)
        return context.makeImage()
    }

    /// Reports from 0 to 1 while it works. Cancelling the task ends it.
    public static func video(_ source: URL, to target: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let asset = AVURLAsset(url: source)
        guard try await asset.load(.isExportable) else { throw ConvertError.unsupported }
        // Without loss and much faster, if the film already has a picture that every player understands.
        var preset = AVAssetExportPresetHighestQuality, isCommon = true
        for track in try await asset.loadTracks(withMediaType: .video) {
            for format in try await track.load(.formatDescriptions) where ![.h264, .hevc].contains(format.mediaSubType) { isCommon = false }
        }
        if isCommon, await AVAssetExportSession.compatibility(ofExportPreset: AVAssetExportPresetPassthrough, with: asset, outputFileType: .mp4) { preset = AVAssetExportPresetPassthrough }
        do { try await export(asset, preset: preset, to: target, progress: progress) } catch {
            guard preset == AVAssetExportPresetPassthrough, !Task.isCancelled else { throw error }
            try? FileManager.default.removeItem(at: target)
            try await export(asset, preset: AVAssetExportPresetHighestQuality, to: target, progress: progress)
        }
    }

    /// Without the place, the date and the device. Picture and sound stay as they are.
    static func cleanVideo(_ source: URL, to target: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await export(AVURLAsset(url: source), preset: AVAssetExportPresetPassthrough, to: target, isClean: true, progress: progress)
    }

    static func smallerVideo(_ source: URL, to target: URL, preset: String, limit: Int64?, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await export(AVURLAsset(url: source), preset: preset, to: target, limit: limit, progress: progress)
    }

    private static func export(_ asset: AVAsset, preset: String, to target: URL, limit: Int64? = nil, isClean: Bool = false, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else { throw ConvertError.unsupported }
        if let limit { session.fileLengthLimit = limit }
        if isClean { session.metadataItemFilter = .forSharing() }
        session.shouldOptimizeForNetworkUse = true
        // Made to be watched while it exports.
        nonisolated(unsafe) let watched = session
        let watching = Task {
            for await state in watched.states(updateInterval: 0.1) { if case .exporting(let now) = state { progress(now.fractionCompleted) } }
        }
        defer { watching.cancel() }
        try await session.export(to: target, as: .mp4)
    }
}
