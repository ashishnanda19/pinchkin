import Core
import Foundation
import Synchronization
import Testing
@testable import Lyrics

// All lyrics here are invented.
private let track = Track(title: "Paper Boats (Live)", artist: "Ada Reed & The Harbour", album: "Tides", duration: 200, sourceBundleID: "x")

@Suite struct LRCTests {
    @Test func readsTimesInOrder() {
        let lines = LRCParser.parse("[ar: Someone]\n[offset:0]\n[01:02.50] second\n[00:01.5][02:00]first and last\r\n[00:30.00]\nno time\n[00:10:25] old style")
        #expect(lines == [LyricLine(time: 1.5, text: "first and last"), LyricLine(time: 10.25, text: "old style"), LyricLine(time: 30, text: ""),
                          LyricLine(time: 62.5, text: "second"), LyricLine(time: 120, text: "first and last")])
    }

    @Test func keepsBracketsInsideTheText() {
        #expect(LRCParser.parse("[00:05.00] sing [softly] शाम की") == [LyricLine(time: 5, text: "sing [softly] शाम की")])
        #expect(LRCParser.parse("").isEmpty)
    }
}

@Suite struct LyricsfileTests {
    private let file = """
    version: '1.0'
    metadata:
      title: Paper Boats
      duration_ms: 200000
    lines:
    - text: La-la, it's paper
      start_ms: 4220
      end_ms: 9260
      words:
      - text: La-
        start_ms: 4220
      - text: 'la, '
        start_ms: 4580
      - text: 'it''s '
        start_ms: 5000
      - text: "paper"
        start_ms: 5400
    - text: No words here
      start_ms: 9360
      end_ms: 14150
      words: []
    plain: |
      - text: not a line
    """

    @Test func joinsSyllablesIntoWords() throws {
        let lines = try #require(LyricsfileParser.parse(file))
        #expect(lines.map(\.text) == ["La-la, it's paper", "No words here"])
        #expect(lines[0].words == [LyricWord(time: 4.22, text: "La-la,"), LyricWord(time: 5, text: "it's"), LyricWord(time: 5.4, text: "paper")])
        #expect(lines[1].words.isEmpty && lines[1].time == 9.36)
    }

    @Test func refusesAnotherLayout() {
        #expect(LyricsfileParser.parse("lines:\n- text: |\n    folded\n  start_ms: 1") == nil)
        #expect(LyricsfileParser.parse("lines:\n- text: a\n  begin: 1") == nil)
        #expect(LyricsfileParser.parse("lines:\n- text: a") == nil)
        #expect(LyricsfileParser.parse("") == nil)
    }
}

@Suite struct TitleMatchTests {
    @Test func ignoresExtrasButNotTheSong() {
        func fits(_ title: String, _ artist: String, _ duration: Double?) -> Bool { TitleMatch.fits(track, title: title, artist: artist, duration: duration) }
        #expect(fits("Paper boats", "Ada Reed", 201.5))
        #expect(fits("PAPER BOATS [Remastered]", "The Harbour, Someone", 199))
        #expect(!fits("Paper Boats", "Ada Reed", 204))
        #expect(!fits("Paper Boats", "Someone Else", 200))
        #expect(!fits("Paper Planes", "Ada Reed", 200))
        #expect(!fits("Paper Boats", "Ada Reed", nil))
    }

    /// The endings Spotify adds. Words that only look like them stay.
    @Test func dropsTitleEndings() {
        #expect(TitleMatch.bare("Paper Boats - Remastered 2011") == "Paper Boats")
        #expect(TitleMatch.bare("Paper Boats - 2011 Remaster") == "Paper Boats")
        #expect(TitleMatch.bare(#"Paper Boats - From "The Harbour""#) == "Paper Boats")
        #expect(TitleMatch.bare(#"Paper Boats (From "The Harbour") - Single Version"#) == "Paper Boats")
        #expect(TitleMatch.bare("Paper Boats - Alive Again") == "Paper Boats - Alive Again")
        #expect(TitleMatch.bare("Paper-Boats") == "Paper-Boats")
    }

    @Test func keepsVowelSigns() {
        #expect(TitleMatch.normalised("तू ही हो") != TitleMatch.normalised("ता हा हा"))
        #expect(TitleMatch.normalised("Tum Hi Ho (From \"X\")") == "tum hi ho")
    }
}

@Suite struct LRCLIBTests {
    private final class Server: Sendable {
        let requests = Mutex<[URLRequest]>([])
        let pauses = Mutex<[TimeInterval]>([])
        let running = Mutex((now: 0, most: 0))
        let folder = FileManager.default.temporaryDirectory.appending(path: "lyrics-\(UUID().uuidString)")
        deinit { try? FileManager.default.removeItem(at: folder) }

        func provider(now: @escaping @Sendable () -> Date = { .now }, _ answer: @escaping @Sendable (Int, URL) -> (Int, String, [String: String])) -> LRCLIBProvider {
            LRCLIBProvider(userAgent: "Test/1", cache: LyricsCache(folder: folder, now: now), fetch: { [self] request in
                let number = requests.withLock { $0.append(request); return $0.count }
                running.withLock { $0.now += 1; $0.most = max($0.most, $0.now) }
                try await Task.sleep(for: .milliseconds(5))
                running.withLock { $0.now -= 1 }
                let (status, body, headers) = answer(number, request.url!)
                return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!)
            }, pause: { [self] seconds in pauses.withLock { $0.append(seconds) } })
        }
        var count: Int { requests.withLock { $0.count } }
        var first: URLRequest? { requests.withLock { $0.first } }
        var firstPause: TimeInterval { pauses.withLock { $0.first } ?? 0 }
        var mostAtOnce: Int { running.withLock { $0.most } }
    }

    private let synced = #"{"trackName":"Paper Boats","artistName":"Ada Reed","duration":200,"instrumental":false,"syncedLyrics":"[00:01.00] hello"}"#

    @Test func asksOnceAndRemembers() async throws {
        let server = Server(), provider = server.provider { _, _ in (200, synced, [:]) }
        #expect(try await provider.lyrics(for: track) == .synced([LyricLine(time: 1, text: "hello")]))
        #expect(try await provider.lyrics(for: track) == .synced([LyricLine(time: 1, text: "hello")]))
        #expect(server.count == 1)
        let request = try #require(server.first), query = try #require(request.url?.query(percentEncoded: false))
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "Test/1")
        #expect(query == "track_name=Paper Boats (Live)&artist_name=Ada Reed & The Harbour&album_name=Tides&duration=200")
    }

    @Test func searchesAndTakesOnlyTheRightSong() async throws {
        let server = Server(), provider = server.provider { _, url in
            url.path.hasSuffix("get") ? (404, "{}", [:]) : (200, #"[{"trackName":"Paper Boats","artistName":"Ada Reed","duration":260,"syncedLyrics":"[00:01.00] wrong"},"# + synced + "]", [:])
        }
        #expect(try await provider.lyrics(for: track) == .synced([LyricLine(time: 1, text: "hello")]))
    }

    @Test func believesNotFoundForADay() async throws {
        let server = Server(), clock = Mutex(Date(timeIntervalSince1970: 0))
        let provider = server.provider(now: { clock.withLock { $0 } }) { _, url in url.path.hasSuffix("get") ? (404, "", [:]) : (200, "[]", [:]) }
        #expect(try await provider.lyrics(for: track) == .notFound)
        #expect(try await provider.lyrics(for: track) == .notFound)
        #expect(server.count == 2)
        clock.withLock { $0 += 90_000 }
        _ = try await provider.lyrics(for: track)
        #expect(server.count == 4)
    }

    @Test func obeysRetryAfter() async throws {
        let server = Server(), provider = server.provider { number, _ in number == 1 ? (429, "", ["Retry-After": "30"]) : (200, synced, [:]) }
        #expect(try await provider.lyrics(for: track) != .notFound)
        #expect(server.firstPause > 29)
    }

    @Test func errorsAreNotCached() async throws {
        let server = Server(), provider = server.provider { number, _ in number == 1 ? (500, "", [:]) : (200, synced, [:]) }
        await #expect(throws: LyricsError.http(500)) { try await provider.lyrics(for: track) }
        #expect(try await provider.lyrics(for: track) != .notFound)
    }

    @Test func oneRequestAtATime() async throws {
        let server = Server(), provider = server.provider { _, _ in (200, synced, [:]) }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for i in 0..<5 {
                group.addTask { _ = try await provider.lyrics(for: Track(title: "Song \(i)", artist: "A", album: nil, duration: nil, sourceBundleID: "x")) }
            }
            try await group.waitForAll()
        }
        #expect(server.count == 5 && server.mostAtOnce == 1)
    }
}

@MainActor
@Suite struct LyricsStoreTests {
    /// Answers the song "slow" late, and ignores that it was cancelled.
    private struct Provider: LyricsProvider {
        func lyrics(for track: Track) async throws -> LyricsResult {
            if track.title == "slow" { await Task.detached { try? await Task.sleep(for: .milliseconds(80)) }.value }
            return .synced([LyricLine(time: 0, text: track.title)])
        }
    }

    @Test func theLogNamesNoSong() throws {
        let address = try #require(URL(string: "https://lrclib.net/api/get?track_name=Secret&artist_name=Singer"))
        let error = URLError(.notConnectedToInternet, userInfo: [NSURLErrorFailingURLErrorKey: address])
        #expect(LyricsStore.reason(error) == "NSURLErrorDomain -1009")
        #expect(LyricsStore.reason(LyricsError.http(500)) == "http(500)")
    }

    @Test func neverShowsALateResult() async throws {
        let store = LyricsStore(provider: Provider(), delay: .zero)
        let slow = Track(title: "slow", artist: "a", album: nil, duration: nil, sourceBundleID: "x")
        let fast = Track(title: "fast", artist: "a", album: nil, duration: nil, sourceBundleID: "x")
        store.follow(slow)
        try await Task.sleep(for: .milliseconds(20))
        store.follow(fast)
        try await Task.sleep(for: .milliseconds(150))
        #expect(store.lines(for: fast).map(\.text) == ["fast"] && store.lines(for: slow).isEmpty && store.state == .ready)
        store.follow(nil)
        #expect(store.lines(for: fast).isEmpty && store.state == .idle)
    }
}
