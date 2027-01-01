import Core
import Foundation
import Synchronization
import Testing
@testable import NowPlaying

private func fixture(_ name: String) throws -> Data {
    try Data(contentsOf: #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures")))
}

private func line(_ payload: String, diff: Bool = false) -> Data { Data(#"{"type":"data","diff":\#(diff),"payload":\#(payload)}"#.utf8) }

@Suite struct LineBufferTests {
    @Test func joinsPiecesAndSplitsLines() {
        var buffer = LineBuffer()
        #expect(buffer.append(Data("ab".utf8)).isEmpty)
        #expect(buffer.append(Data("c\n\nde\nf".utf8)) == [Data("abc".utf8), Data("de".utf8)])
        #expect(buffer.append(Data("\n".utf8)) == [Data("f".utf8)])
    }

    @Test func handlesAVeryLongLine() {
        var buffer = LineBuffer(), lines: [Data] = []
        for _ in 0..<100 { lines += buffer.append(Data(repeating: 65, count: 20_000)) }
        lines += buffer.append(Data("\n".utf8))
        #expect(lines.map(\.count) == [2_000_000])
    }
}

@Suite struct AdapterStateTests {
    private let start = Date(timeIntervalSince1970: 1000)

    /// Real output of this Mac; only the cover is replaced.
    @Test func readsRealOutput() throws {
        var state = AdapterState()
        try state.apply(line: fixture("stream-music.json").dropLast(), now: start)
        let shown = state.snapshot(canControl: true, now: start)
        #expect(shown.track?.title == "LA Girls" && shown.track?.artist == "Charlie Puth" && shown.track?.album == "Voicenotes")
        #expect(shown.track?.duration == 197.164 && shown.track?.sourceBundleID == "com.apple.Music")
        #expect(shown.artwork != nil)
        for id in [0, 1, 2, 4, 5, 24] { #expect(state.allows(id)) }
        #expect(!state.allows(17) && !state.allows(999))

        var listed = AdapterState()
        try listed.apply(list: fixture("get-music.json"), player: .music, now: start)
        #expect(listed.snapshot(canControl: false, now: start).track == shown.track)
    }

    @Test func mergesChangesAndRemovesNulls() throws {
        var state = AdapterState()
        try state.apply(line: line(#"{"title":"A","artist":"B","bundleIdentifier":"com.apple.Music","playing":true,"playbackRate":1,"elapsedTimeMicros":2000000,"timestampEpochMicros":1000000000}"#), now: start)
        try state.apply(line: line(#"{"artist":null,"artworkData":"AAEC"}"#, diff: true), now: start)
        let shown = state.snapshot(canControl: true, now: start)
        #expect(shown.track?.title == "A" && shown.track?.artist == nil && shown.artwork == Data([0, 1, 2]))
        #expect(shown.position(at: start + 3) == 5)
        try state.apply(line: line("{}"), now: start)
        #expect(state.snapshot(canControl: true, now: start) == .empty)
    }

    /// Pausing can arrive before the new position. The position must stay where the music stopped.
    @Test func pauseDoesNotJumpBack() throws {
        var state = AdapterState()
        try state.apply(line: line(#"{"title":"A","bundleIdentifier":"com.apple.Music","playing":true,"playbackRate":1,"elapsedTimeMicros":0,"timestampEpochMicros":1000000000}"#), now: start)
        try state.apply(line: line(#"{"playing":false}"#, diff: true), now: start + 30)
        #expect(state.snapshot(canControl: true, now: start + 40).position(at: start + 50) == 30)
        try state.apply(line: line(#"{"playbackRate":0,"elapsedTimeMicros":30100000,"timestampEpochMicros":1030000000}"#, diff: true), now: start + 31)
        #expect(state.snapshot(canControl: true, now: start + 40).position(at: start + 50) == 30.1)
    }

    @Test func rejectsWhatItCannotRead() {
        var state = AdapterState()
        #expect(throws: (any Error).self) { try state.apply(line: Data("oops".utf8), now: start) }
        #expect(throws: AdapterError.unreadable) { try state.apply(line: Data("[]".utf8), now: start) }
    }

    @Test func liveStreamsHaveNoDuration() throws {
        var state = AdapterState()
        try state.apply(line: line(#"{"title":"Radio","bundleIdentifier":"com.apple.Music","playing":true,"durationMicros":0}"#), now: start)
        #expect(state.snapshot(canControl: true, now: start).track?.duration == nil)
    }
}

/// Stands in for Music, Spotify and the question of macOS.
private final class FakeRemote: PlayerRemote {
    private struct State { var access = PlayerAccess.allowed, answer = PlayerAccess.allowed, thinking = Duration.zero, calls: [String] = [], onCommand: @Sendable () -> Void = {} }
    private let state = Mutex(State())
    var access: PlayerAccess { get { state.withLock(\.access) } set { state.withLock { $0.access = newValue } } }
    var answer: PlayerAccess { get { state.withLock(\.answer) } set { state.withLock { $0.answer = newValue } } }
    var thinking: Duration { get { state.withLock(\.thinking) } set { state.withLock { $0.thinking = newValue } } }
    var onCommand: @Sendable () -> Void { get { state.withLock(\.onCommand) } set { state.withLock { $0.onCommand = newValue } } }
    var calls: [String] { state.withLock(\.calls) }

    func access(to player: Player, asking: Bool) async -> PlayerAccess {
        guard asking, access == .undecided else { return access }
        try? await Task.sleep(for: thinking)
        access = answer
        return access
    }
    func send(_ command: PlaybackCommand, to player: Player) async throws { note("\(player.rawValue) \(command)") }
    func seek(to seconds: TimeInterval, in player: Player) async throws { note("\(player.rawValue) seek \(seconds)") }
    private func note(_ call: String) { state.withLock { $0.calls.append(call) }; onCommand() }
}

@Suite struct AppleEventTests {
    private let target = NSAppleEventDescriptor.null()

    /// The codes that `sdef` prints for both apps.
    @Test func usesTheCodesOfEachPlayer() {
        func code(_ command: PlaybackCommand, _ player: Player) -> String {
            let event = AppleEventRemote.event(for: command, player: player, target: target)
            return [event.eventClass, event.eventID].map { code in String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }, as: UTF8.self) }.joined()
        }
        let commands: [PlaybackCommand] = [.play, .pause, .togglePlayPause, .next, .previous]
        #expect(commands.map { code($0, .music) } == ["hookPlay", "hookPaus", "hookPlPs", "hookNext", "hookBack"])
        #expect(commands.map { code($0, .spotify) } == ["spfyPlay", "spfyPaus", "spfyPlPs", "spfyNext", "spfyPrev"])
    }

    @Test func seekingSetsThePosition() {
        let event = AppleEventRemote.seekEvent(to: 42.5, target: target)
        #expect(event.paramDescriptor(forKeyword: AppleEventRemote.code("data"))?.doubleValue == 42.5)
        #expect(event.paramDescriptor(forKeyword: AppleEventRemote.code("----"))?.descriptorType == AppleEventRemote.code("obj "))
    }
}

/// Runs the provider against `fake-adapter.pl`, with real processes.
@Suite struct LivePlayerProviderTests {
    private final class Fake {
        let folder: URL
        let provider: LivePlayerProvider
        let remote = FakeRemote()
        var updates: AsyncStream<PlaybackSnapshot>.Iterator

        init() throws {
            folder = FileManager.default.temporaryDirectory.appending(path: "fake-adapter-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data().write(to: folder.appending(path: "stream"))
            let script = try #require(Bundle.module.url(forResource: "fake-adapter.pl", withExtension: nil, subdirectory: "Fixtures"))
            provider = LivePlayerProvider(files: AdapterFiles(script: script, framework: folder, testClient: folder.appending(path: "client")), remote: remote,
                                          pollInterval: .milliseconds(50), runningPlayers: { Player.allCases })
            updates = provider.snapshots.makeAsyncIterator()
        }

        deinit { try? FileManager.default.removeItem(at: folder) }

        func say(_ text: Data) throws {
            let handle = try FileHandle(forWritingTo: folder.appending(path: "stream"))
            try handle.seekToEnd()
            try handle.write(contentsOf: text + Data("\n".utf8))
            try handle.close()
        }

        func write(_ name: String, _ text: String) throws { try Data(text.utf8).write(to: folder.appending(path: name)) }
        func read(_ name: String) -> String { (try? String(contentsOf: folder.appending(path: name), encoding: .utf8)) ?? "" }

        func childIsAlive() async -> Bool {
            guard let pid = pid_t(read("pid")) else { return false }
            for _ in 0..<100 where kill(pid, 0) == 0 { try? await Task.sleep(for: .milliseconds(20)) }
            return kill(pid, 0) == 0
        }

        /// Waits for a snapshot that fits, or nil when the provider gives up.
        func next(where fits: (PlaybackSnapshot) -> Bool) async -> PlaybackSnapshot? {
            while let new = await updates.next() { if fits(new) { return new } }
            return nil
        }
    }

    private let music = #"{"title":"Song","bundleIdentifier":"com.apple.Music","playing":true,"playbackRate":1,"durationMicros":100000000,"elapsedTimeMicros":0,"supportedCommands":[{"id":2,"enabled":true},{"id":4,"enabled":false},{"id":24,"enabled":true}]}"#
    private let browser = #"{"title":"Video","bundleIdentifier":"com.example.browser","playing":true,"supportedCommands":[{"id":2,"enabled":true}]}"#

    @Test(.timeLimit(.minutes(1))) func controlsMusicWhileItIsActive() async throws {
        let fake = try Fake()
        try fake.say(line(music))
        try await fake.provider.start()
        let shown = await fake.next { $0.track != nil }
        #expect(shown?.track?.title == "Song" && shown?.canControl == true && shown?.isPlaying == true)
        try await fake.provider.send(.togglePlayPause)
        try await fake.provider.seek(to: 42.5)
        #expect(fake.read("calls").contains("send 2\n") && fake.read("calls").contains("seek 42500000\n"))
        #expect(await fake.next { $0.position(at: .now) >= 42 } != nil)
        // Music says that it cannot skip now.
        await #expect(throws: AdapterError.notAvailable) { try await fake.provider.send(.next) }
        await fake.provider.stop()
        #expect(await !fake.childIsAlive())
    }

    private var resting: String { music.replacing(#""playing":true,"playbackRate":1"#, with: #""playing":false,"playbackRate":0"#) }

    /// A browser with a paused video is the active player. The adapter would control the browser, so it must not be used.
    @Test(.timeLimit(.minutes(1))) func controlsMusicBehindAnotherAppDirectly() async throws {
        let fake = try Fake()
        try fake.write("get-com.apple.Music", "[" + resting + "]")
        try fake.say(line(browser))
        try await fake.provider.start()
        let shown = await fake.next { $0.track != nil }
        #expect(shown?.track?.title == "Song" && shown?.canControl == true && shown?.isPlaying == false)
        // The change shows at once and not at the next regular reading.
        fake.remote.onCommand = { [folder = fake.folder, music] in try? Data("[\(music)]".utf8).write(to: folder.appending(path: "get-com.apple.Music")) }
        try await fake.provider.send(.togglePlayPause)
        #expect(await fake.next { $0.isPlaying }?.track?.title == "Song")
        try await fake.provider.seek(to: 500)
        #expect(fake.remote.calls == ["com.apple.Music togglePlayPause", "com.apple.Music seek 100.0"])
        #expect(!fake.read("calls").contains("send") && !fake.read("calls").contains("seek"))
        // Music becomes the active player: the adapter is used again.
        try fake.say(line(music))
        for _ in 0..<100 where !fake.read("calls").contains("send 2\n") {
            try await fake.provider.send(.togglePlayPause)
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(fake.read("calls").contains("send 2\n"))
        await fake.provider.stop()
        await #expect(throws: AdapterError.notAvailable) { try await fake.provider.send(.play) }
    }

    @Test(.timeLimit(.minutes(1))) func aRefusalIsShownAndCanBeTakenBack() async throws {
        let fake = try Fake()
        fake.remote.access = .undecided
        fake.remote.answer = .refused
        try fake.write("get-com.apple.Music", "[" + resting + "]")
        try fake.say(line(browser))
        try await fake.provider.start()
        // Not asked yet, so the buttons are on. The first click asks.
        #expect(await fake.next { $0.track != nil }?.canControl == true)
        await #expect(throws: AdapterError.refused) { try await fake.provider.send(.next) }
        let shown = await fake.next { $0.isRefused }
        #expect(shown?.canControl == false && fake.remote.calls.isEmpty)
        // Allowed in System Settings later.
        fake.remote.access = .allowed
        #expect(await fake.next { !$0.isRefused }?.canControl == true)
        await fake.provider.stop()
    }

    /// Clicks while macOS asks must not all be carried out after the answer.
    @Test(.timeLimit(.minutes(1))) func clicksDoNotPileUpBehindTheQuestion() async throws {
        let fake = try Fake()
        fake.remote.access = .undecided
        fake.remote.thinking = .milliseconds(300)
        try fake.write("get-com.apple.Music", "[" + resting + "]")
        try fake.say(line(browser))
        try await fake.provider.start()
        _ = await fake.next { $0.track != nil }
        let provider = fake.provider
        let first = Task { try await provider.send(.next) }
        try await Task.sleep(for: .milliseconds(100))
        await #expect(throws: AdapterError.notAvailable) { try await provider.send(.next) }
        try await first.value
        #expect(fake.remote.calls == ["com.apple.Music next"])
        await fake.provider.stop()
    }

    /// Invented, like `browser`: Spotify is not on this Mac. It offers no toggle, to check the other way.
    private func spotify(playing: Bool) -> String {
        #"{"title":"Tune","bundleIdentifier":"com.spotify.client","playing":\#(playing),"playbackRate":\#(playing ? 1 : 0),"durationMicros":90000000,"elapsedTimeMicros":0,"supportedCommands":[{"id":0,"enabled":true},{"id":1,"enabled":true},{"id":4,"enabled":true}]}"#
    }

    @Test(.timeLimit(.minutes(1))) func followsTheActivePlayer() async throws {
        let fake = try Fake()
        try fake.say(line(music))
        try await fake.provider.start()
        #expect(await fake.next { $0.track != nil }?.track?.sourceBundleID == "com.apple.Music")
        try fake.say(line(spotify(playing: true)))
        let shown = await fake.next { $0.track?.title == "Tune" }
        #expect(shown?.track?.sourceBundleID == "com.spotify.client" && shown?.canControl == true && shown?.isPlaying == true)
        try await fake.provider.send(.togglePlayPause)
        try await fake.provider.send(.next)
        #expect(fake.read("calls").contains("send 1\nsend 4\n"))
        await #expect(throws: AdapterError.notAvailable) { try await fake.provider.seek(to: 5) }
        try fake.say(line(spotify(playing: false)))
        #expect(await fake.next { !$0.isPlaying }?.track?.title == "Tune")
        try await fake.provider.send(.togglePlayPause)
        #expect(fake.read("calls").hasSuffix("send 0\n"))
        await fake.provider.stop()
    }

    @Test(.timeLimit(.minutes(1))) func behindAnotherAppThePlayingOneIsShown() async throws {
        let fake = try Fake()
        try fake.write("get-com.apple.Music", "[" + resting + "]")
        try fake.write("get-com.spotify.client", "[" + spotify(playing: true) + "]")
        try fake.say(line(browser))
        try await fake.provider.start()
        #expect(await fake.next { $0.track != nil }?.track?.title == "Tune")
        // Both rest: the one on screen stays.
        try fake.write("get-com.spotify.client", "[" + spotify(playing: false) + "]")
        #expect(await fake.next { !$0.isPlaying }?.track?.title == "Tune")
        try fake.write("get-com.apple.Music", "[" + music + "]")
        #expect(await fake.next { $0.isPlaying }?.track?.title == "Song")
        // One quits, the other is still there.
        try fake.write("get-com.apple.Music", "[]")
        #expect(await fake.next { $0.track?.title != "Song" }?.track?.title == "Tune")
        await fake.provider.stop()
    }

    @Test(.timeLimit(.minutes(1))) func aFailedSelfTestEndsTheUpdates() async throws {
        let fake = try Fake()
        try fake.write("broken", "")
        await #expect(throws: AdapterError.notWorking(status: 4)) { try await fake.provider.start() }
        #expect(await fake.next { $0.track != nil } == nil)
        #expect(!fake.read("calls").contains("stream"))
    }

    @Test(.timeLimit(.minutes(1))) func anErrorIsNotRestarted() async throws {
        let fake = try Fake()
        try fake.say(line(music))
        try fake.say(Data("crash".utf8))
        try await fake.provider.start()
        #expect(await fake.next { _ in false } == nil)
        #expect(fake.read("calls").components(separatedBy: "stream").count == 2)
    }

    @Test(.timeLimit(.minutes(1))) func continuesAfterSleep() async throws {
        let fake = try Fake()
        try fake.say(line(music))
        try await fake.provider.start()
        _ = await fake.next { $0.isPlaying }
        await fake.provider.stop()
        #expect(await fake.next { !$0.isPlaying }?.track?.title == "Song")
        try await fake.provider.start()
        #expect(await fake.next { $0.isPlaying }?.track?.title == "Song")
        await fake.provider.stop()
    }
}

@MainActor
@Suite struct StoreTests {
    private actor Script: NowPlayingProvider {
        nonisolated let snapshots: AsyncStream<PlaybackSnapshot>
        nonisolated let continuation: AsyncStream<PlaybackSnapshot>.Continuation
        init() { (snapshots, continuation) = AsyncStream.makeStream() }
        func start() {}
        func stop() {}
        func send(_ command: PlaybackCommand) {}
        func seek(to seconds: TimeInterval) {}
    }

    private func wait(_ done: () -> Bool) async { for _ in 0..<200 where !done() { try? await Task.sleep(for: .milliseconds(10)) } }

    private func snapshot(_ title: String, artwork: Data?) -> PlaybackSnapshot {
        PlaybackSnapshot(track: Track(title: title, artist: nil, album: nil, duration: 9, sourceBundleID: "x"), isPlaying: true, elapsed: 0, measuredAt: .now, rate: 1, artwork: artwork)
    }

    @Test func lateArtworkDoesNotFlash() async {
        let script = Script(), store = PlaybackStore(provider: script, artworkGrace: .milliseconds(150))
        store.start()
        script.continuation.yield(snapshot("one", artwork: MockNowPlayingProvider.gradientPNG(from: 0, to: 0xFFFFFF)))
        await wait { store.artwork != nil }
        script.continuation.yield(snapshot("two", artwork: nil))
        await wait { store.snapshot.track?.title == "two" }
        #expect(store.artwork != nil)
        #expect(store.artworkID?.hasPrefix(snapshot("one", artwork: nil).track?.id ?? "?") == true)
        // It never came, so the old cover must go.
        await wait { store.artwork == nil }
        #expect(store.artwork == nil && store.artworkID == nil)
        await store.stop()
    }

    @Test func noticesWhenDetectionFails() async {
        let script = Script(), store = PlaybackStore(provider: script)
        store.start()
        #expect(store.isDetectionWorking)
        script.continuation.finish()
        await wait { !store.isDetectionWorking }
        #expect(!store.isDetectionWorking)
    }
}
