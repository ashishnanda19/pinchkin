import Core

public protocol LyricsProvider: Sendable {
    func lyrics(for track: Track) async throws -> LyricsResult
}

public enum LyricsResult: Equatable, Sendable {
    case synced([LyricLine]), plain(String), instrumental, notFound
}
