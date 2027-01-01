import Core
import Foundation
import Testing
@testable import NowPlaying

/// A clock the test moves by hand.
private final class ManualClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date = Date(timeIntervalSince1970: 1000)
    var now: Date { lock.withLock { date } }
    func advance(_ seconds: TimeInterval) { lock.withLock { date += seconds } }
}

@Suite struct MockProviderTests {
    private let clock = ManualClock()
    private let provider: MockNowPlayingProvider

    init() {
        provider = MockNowPlayingProvider(now: { [clock] in clock.now })
    }

    private func next() async -> PlaybackSnapshot? {
        var iterator = provider.snapshots.makeAsyncIterator()
        return await iterator.next()
    }

    @Test func startsPlayingTheFirstTrack() async throws {
        await provider.start()
        let s = try #require(await next())
        #expect(s.isPlaying && s.rate == 1 && s.track?.title == "Evening Signal")
    }

    @Test func pauseKeepsThePosition() async throws {
        await provider.start()
        clock.advance(30)
        await provider.send(.pause)
        let s = try #require(await next())
        #expect(!s.isPlaying && s.elapsed == 30)
    }

    @Test func previousWrapsAround() async throws {
        await provider.start()
        await provider.send(.previous)
        let s = try #require(await next())
        #expect(s.track?.title == "Untitled Live Stream" && s.artwork == nil && s.track?.duration == nil)
    }

    @Test func seekIsClamped() async throws {
        await provider.start()
        // While it plays, reaching the end also starts the next track, which could arrive first.
        await provider.send(.pause)
        await provider.seek(to: 9999)
        #expect(try #require(await next()).elapsed == 214)
    }

    @Test func sampleArtworkDecodes() async throws {
        let data = try #require(MockNowPlayingProvider.sampleItems[0].artwork)
        let image = try #require(await PlaybackStore.thumbnail(from: data, maxPixels: 256))
        #expect(image.width == 256)
    }

    @Test func emptyLibraryNeverPlays() async throws {
        let empty = MockNowPlayingProvider(items: [])
        await empty.start()
        await empty.send(.next)
        await empty.seek(to: 5)
        var iterator = empty.snapshots.makeAsyncIterator()
        #expect(try #require(await iterator.next()) == .empty)
    }
}

@MainActor
@Test(.timeLimit(.minutes(1))) func storeFollowsTheProvider() async throws {
    let store = PlaybackStore(provider: MockNowPlayingProvider(), artworkGrace: .zero)
    var titles: [String?] = []
    store.onChange = { titles.append($0.track?.title) }
    store.start()
    while store.artwork == nil { try await Task.sleep(for: .milliseconds(10)) }
    store.send(.previous)
    while store.snapshot.track?.title != "Untitled Live Stream" { try await Task.sleep(for: .milliseconds(10)) }
    // The old cover goes a moment after the track. The time limit catches one that stays.
    while store.artwork != nil { try await Task.sleep(for: .milliseconds(10)) }
    #expect(titles.last == "Untitled Live Stream")
    await store.stop()
}
