import Foundation

public struct Track: Equatable, Sendable {
    /// Stable key built from bundle id, title, artist and album.
    public let id: String
    public let title: String
    public let artist: String?
    public let album: String?
    public let duration: TimeInterval?
    public let sourceBundleID: String

    public init(title: String, artist: String?, album: String?, duration: TimeInterval?, sourceBundleID: String) {
        // The unit separator cannot appear in ordinary metadata, so the parts cannot run together.
        id = [sourceBundleID, title, artist ?? "", album ?? ""].joined(separator: "\u{1F}")
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.sourceBundleID = sourceBundleID
    }
}

public struct PlaybackSnapshot: Equatable, Sendable {
    public let track: Track?
    public let isPlaying: Bool
    public let elapsed: TimeInterval
    public let measuredAt: Date
    public let rate: Double
    public let artwork: Data?
    /// False while the player can be read but not controlled.
    public let canControl: Bool
    /// True when that is because the user does not let this app control the player.
    public let isRefused: Bool

    public init(track: Track?, isPlaying: Bool, elapsed: TimeInterval, measuredAt: Date, rate: Double, artwork: Data?, canControl: Bool = true, isRefused: Bool = false) {
        self.track = track
        self.isPlaying = isPlaying
        self.elapsed = elapsed
        self.measuredAt = measuredAt
        self.rate = rate
        self.artwork = artwork
        self.canControl = canControl
        self.isRefused = isRefused
    }

    public static let empty = PlaybackSnapshot(
        track: nil, isPlaying: false, elapsed: 0, measuredAt: .distantPast, rate: 0, artwork: nil, canControl: false)

    /// Playback position at `date`, clamped to 0...duration. Without a duration only the lower bound applies.
    public func position(at date: Date) -> TimeInterval {
        let raw = isPlaying ? elapsed + date.timeIntervalSince(measuredAt) * rate : elapsed
        return min(max(raw, 0), max(track?.duration ?? .infinity, 0))
    }
}

public enum PlaybackCommand: Sendable, Equatable {
    case play, pause, togglePlayPause, next, previous
}

/// One line of lyrics and the time in the song at which it is sung.
public struct LyricLine: Equatable, Sendable {
    public let time: TimeInterval
    public let text: String
    /// The time of each word, when the source knows it. Otherwise empty.
    public let words: [LyricWord]

    public init(time: TimeInterval, text: String, words: [LyricWord] = []) {
        (self.time, self.text, self.words) = (time, text, words)
    }
}

public struct LyricWord: Equatable, Sendable {
    public let time: TimeInterval
    public let text: String

    public init(time: TimeInterval, text: String) {
        (self.time, self.text) = (time, text)
    }
}
