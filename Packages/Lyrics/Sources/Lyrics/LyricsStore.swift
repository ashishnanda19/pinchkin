import Core
import Foundation
import Observation

/// The lyrics of the current song, for views. Only the newest song counts: older requests are cancelled and their results dropped.
@MainActor
@Observable
public final class LyricsStore {
    public enum State: Equatable, Sendable { case idle, loading, ready, unavailable, failed }

    public private(set) var state = State.idle
    private var lines: [LyricLine] = []
    private var trackID: String?

    @ObservationIgnored private let provider: any LyricsProvider
    @ObservationIgnored private let delay: Duration
    @ObservationIgnored private let retryDelay: Duration
    @ObservationIgnored private var loading: Task<Void, Never>?

    /// `delay` spares the service while someone skips through songs.
    public init(provider: any LyricsProvider, delay: Duration = .milliseconds(300), retryDelay: Duration = .seconds(15)) {
        (self.provider, self.delay, self.retryDelay) = (provider, delay, retryDelay)
    }

    /// The timed lines of `track`, or none while they load and for any other song.
    public func lines(for track: Track) -> [LyricLine] { track.id == trackID ? lines : [] }

    /// Loads the lyrics of `track`. nil means that nobody needs lyrics now.
    public func follow(_ track: Track?) {
        guard track?.id != trackID else { return }
        loading?.cancel()
        (trackID, lines, state) = (track?.id, [], track == nil ? .idle : .loading)
        guard let track else { return }
        loading = Task { [weak self, provider, delay, retryDelay] in
            do { try await Task.sleep(for: delay) } catch { return }
            for attempt in 1...3 {
                do {
                    let result = try await provider.lyrics(for: track)
                    guard !Task.isCancelled else { return }
                    self?.finish(result)
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    Log.lyrics.error("attempt \(attempt) failed: \(Self.reason(error), privacy: .public)")
                    self?.state = .failed
                    do { try await Task.sleep(for: retryDelay) } catch { return }
                }
            }
        }
    }

    /// For the log. The full text of a network error holds the address, and with it the title and the artist.
    static func reason(_ error: any Error) -> String {
        if let error = error as? LyricsError { return "\(error)" }
        let error = error as NSError
        return "\(error.domain) \(error.code)"
    }

    private func finish(_ result: LyricsResult) {
        if case .synced(let lines) = result { (self.lines, state) = (lines, .ready) } else { state = .unavailable }
    }
}
