import Foundation
import Testing
@testable import Updates

/// What installed copies see on GitHub right now: LIVE_UPDATE=1 swift test --filter LiveFeed
@Suite struct LiveFeed {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LIVE_UPDATE"] != nil)) func newestReleaseIsGenuine() async throws {
        let feed = try #require(UpdateFeed.standard), release = try await feed.latest()
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let image = try await feed.download(release, into: folder) { _ in }
        #expect(image.lastPathComponent == "Pinchkin-\(release.version).dmg")
        print("LIVE \(feed.place) offers \(release.version), build \(release.build)")
    }
}
