import Core
import CryptoKit
import Foundation

/// Where updates come from. `scripts/release.sh` puts both files there.
public struct UpdateFeed: Sendable {
    let url: URL
    let key: Curve25519.Signing.PublicKey

    public init(url: URL, key: Curve25519.Signing.PublicKey) { (self.url, self.key) = (url, key) }

    /// The newest release on GitHub. Whoever could change something there could still install nothing: only what is signed
    /// with our key is accepted, and that key is not on GitHub.
    public static let standard: UpdateFeed? = Data(base64Encoded: "PQSDZpaQy/vZaLzl0Y58VkkK8sxTR8XGTfGhxOtfUJ4=").flatMap { try? Curve25519.Signing.PublicKey(rawRepresentation: $0) }.map {
        #if DEBUG
        // `scripts/test-update.sh` has its own feed.
        if let path = ProcessInfo.processInfo.environment["NOTCH_UPDATE_FEED"] { return UpdateFeed(url: URL(filePath: path), key: $0) }
        #endif
        return UpdateFeed(url: AppInfo.website.appending(path: "releases/latest/download/update.json"), key: $0)
    }

    /// For the settings: the folder or the website.
    public var place: String { url.isFileURL ? url.deletingLastPathComponent().path(percentEncoded: false) : url.host() ?? "" }
    public var isOnThisMac: Bool { url.isFileURL }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        return URLSession(configuration: configuration)
    }()

    func latest() async throws -> Release {
        guard url.isFileURL || url.scheme == "https" else { throw UpdateError.unreachable }
        if url.isFileURL, !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) { throw UpdateError.nothingPublished }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        let answer: (data: Data, response: URLResponse)
        do { answer = try await Self.session.data(for: request) } catch { throw UpdateError.unreachable }
        if let status = (answer.response as? HTTPURLResponse)?.statusCode, status != 200 { throw status == 404 ? UpdateError.nothingPublished : .unreachable }
        guard answer.data.count < 100_000, let signed = try? JSONDecoder().decode(SignedRelease.self, from: answer.data) else { throw UpdateError.notGenuine }
        return try signed.opened(with: key)
    }

    /// Loads the disk image into `folder` and checks that it is the one that was published.
    func download(_ release: Release, into folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let source = url.deletingLastPathComponent().appending(path: release.file), target = folder.appending(path: release.file)
        let loaded: (file: URL, response: URLResponse)
        do { loaded = try await Self.session.download(for: URLRequest(url: source), delegate: ProgressReporter(progress)) } catch { throw UpdateError.unreachable }
        if let status = (loaded.response as? HTTPURLResponse)?.statusCode, status != 200 { throw UpdateError.unreachable }
        try FileManager.default.moveItem(at: loaded.file, to: target)
        let bytes = try Data(contentsOf: target, options: .mappedIfSafe)
        guard bytes.count == release.size, SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == release.sha256.lowercased() else { throw UpdateError.damaged }
        return target
    }
}

private final class ProgressReporter: NSObject, URLSessionTaskDelegate {
    private let report: @Sendable (Double) -> Void
    /// Set once, before the task starts.
    nonisolated(unsafe) private var observation: NSKeyValueObservation?

    init(_ report: @escaping @Sendable (Double) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        observation = task.progress.observe(\.fractionCompleted) { [report] progress, _ in report(progress.fractionCompleted) }
    }
}
