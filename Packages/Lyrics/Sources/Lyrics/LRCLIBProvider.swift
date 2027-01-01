import Core
import Foundation

public enum LyricsError: Error, Equatable {
    case http(Int)
    case noAnswer
}

/// Lyrics from lrclib.net, with a cache on disk. For the prototype only: the free service grants no licence to
/// display lyrics in an app that is sold.
///
/// Sends title, artist, album and duration of the song, and nothing else about the user.
public actor LRCLIBProvider: LyricsProvider {
    typealias Fetch = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    /// One entry of LRCLIB's answers.
    struct Entry: Codable, Equatable {
        var trackName, artistName: String?
        var duration: Double?
        var instrumental: Bool?
        var plainLyrics, syncedLyrics, lyricsfile: String?

        var result: LyricsResult {
            if instrumental == true { return .instrumental }
            // Word times first, then line times.
            if let lyricsfile, let lines = LyricsfileParser.parse(lyricsfile), lines.contains(where: { !$0.words.isEmpty }) { return .synced(lines) }
            if let syncedLyrics, case let lines = LRCParser.parse(syncedLyrics), lines.contains(where: { !$0.text.isEmpty }) { return .synced(lines) }
            if let plainLyrics, !plainLyrics.isEmpty { return .plain(plainLyrics) }
            return .notFound
        }

        var worth: Int {
            guard case .synced(let lines) = result else { return result == .notFound ? 0 : 1 }
            return lines.contains { !$0.words.isEmpty } ? 3 : 2
        }
    }

    private let fetch: Fetch
    private let cache: LyricsCache
    private let userAgent: String
    private let pause: @Sendable (TimeInterval) async throws -> Void
    /// The request that is running. The next one waits for it.
    private var current: Task<Void, Never>?
    private var quietUntil = Date.distantPast

    public init(userAgent: String, cacheFolder: URL) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        let session = URLSession(configuration: configuration)
        self.init(userAgent: userAgent, cache: LyricsCache(folder: cacheFolder), fetch: { request in
            let (data, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse else { throw LyricsError.noAnswer }
            return (data, response)
        }, pause: { try await Task.sleep(for: .seconds($0)) })
    }

    init(userAgent: String, cache: LyricsCache, fetch: @escaping Fetch, pause: @escaping @Sendable (TimeInterval) async throws -> Void) {
        (self.userAgent, self.cache, self.fetch, self.pause) = (userAgent, cache, fetch, pause)
    }

    public func lyrics(for track: Track) async throws -> LyricsResult {
        guard let artist = track.artist else { return .notFound }
        if let known = cache.entry(for: track.id) { return known.result }
        let entry = try await find(track, artist: artist)
        cache.store(entry, for: track.id)
        return entry.result
    }

    private func find(_ track: Track, artist: String) async throws -> Entry {
        var query = [URLQueryItem(name: "track_name", value: track.title), URLQueryItem(name: "artist_name", value: artist)]
        if let album = track.album { query.append(URLQueryItem(name: "album_name", value: album)) }
        if let duration = track.duration { query.append(URLQueryItem(name: "duration", value: String(Int(duration.rounded())))) }
        let exact = try await get("get", query).map { try JSONDecoder().decode(Entry.self, from: $0) }
        if let exact, exact.worth >= 2 || exact.instrumental == true { return exact }

        // Catalogues write titles and credits differently, so search with the bare title and the first artist.
        let title = TitleMatch.bare(track.title)
        let first = artist.split(separator: /\s*(,|;|&|\/)\s*/).first.map(String.init) ?? artist
        let search = [URLQueryItem(name: "track_name", value: title.isEmpty ? track.title : title), URLQueryItem(name: "artist_name", value: first)]
        let found = try await get("search", search).map { try JSONDecoder().decode([Entry].self, from: $0) } ?? []
        let best = found.filter { TitleMatch.fits(track, title: $0.trackName ?? "", artist: $0.artistName ?? "", duration: $0.duration) }
            .max { $0.worth < $1.worth }
        return [exact, best].compactMap(\.self).max { $0.worth < $1.worth } ?? Entry()
    }

    /// nil when there is no such song. Requests run one after the other.
    private func get(_ path: String, _ query: [URLQueryItem]) async throws -> Data? {
        while let running = current { await running.value }
        try Task.checkCancellation()
        let (done, finish) = AsyncStream.makeStream(of: Void.self)
        current = Task { for await _ in done {} }
        defer {
            finish.finish()
            current = nil
        }
        guard var parts = URLComponents(string: "https://lrclib.net/api/\(path)") else { throw LyricsError.noAnswer }
        parts.queryItems = query
        // A plus sign would be read as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacing("+", with: "%2B")
        guard let url = parts.url else { throw LyricsError.noAnswer }
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        for attempt in 0..<2 {
            let wait = quietUntil.timeIntervalSinceNow
            if wait > 0 { try await pause(wait) }
            let (data, response) = try await fetch(request)
            switch response.statusCode {
            case 200: return data
            case 404: return nil
            case 429 where attempt == 0:
                // Obeyed by every later request too. The random part keeps many apps from returning together.
                let seconds = response.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 5
                quietUntil = .now + min(max(seconds, 1), 120) + .random(in: 0...1)
            default: throw LyricsError.http(response.statusCode)
            }
        }
        throw LyricsError.http(429)
    }
}

/// One small file per song. "Not found" is only believed for a day.
struct LyricsCache: Sendable {
    let folder: URL
    var now: @Sendable () -> Date = { .now }

    private struct Record: Codable {
        let savedAt: Date
        let entry: LRCLIBProvider.Entry
    }

    private func file(_ id: String) -> URL { folder.appending(path: Digest.name(for: id) + ".json") }

    func entry(for id: String) -> LRCLIBProvider.Entry? {
        guard let data = try? Data(contentsOf: file(id)), let record = try? JSONDecoder().decode(Record.self, from: data) else { return nil }
        // Songs without times may get them later.
        let isFinal = record.entry.worth >= 2 || record.entry.instrumental == true
        return isFinal || now().timeIntervalSince(record.savedAt) < 86_400 ? record.entry : nil
    }

    func store(_ entry: LRCLIBProvider.Entry, for id: String) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try JSONEncoder().encode(Record(savedAt: now(), entry: entry)).write(to: file(id), options: .atomic)
        } catch { Log.lyrics.error("cache not written: \(error.localizedDescription, privacy: .public)") }
    }
}
