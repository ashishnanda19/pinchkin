import CoreGraphics
import Foundation
import Vision

/// Reads what stands in pictures. Apple's own models do it on this Mac.
public enum PictureReader {
    /// The lines from top to bottom. Empty if there is no text.
    @concurrent
    public static func text(in url: URL) async throws -> String {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        return try await request.perform(on: url).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    /// What is in the first code that can be read, or nil.
    @concurrent
    public static func code(in url: URL) async throws -> String? {
        try await DetectBarcodesRequest().perform(on: url).compactMap(\.payloadString).first { !$0.isEmpty }
    }
}
