import Core
import Foundation

/// Splits a byte stream into lines. Artwork lines are far larger than one read, so a line arrives in many pieces.
struct LineBuffer {
    private var partial = Data()

    mutating func append(_ data: Data) -> [Data] {
        var lines: [Data] = []
        var rest = data[...]
        while let end = rest.firstIndex(of: 0x0A) {
            partial.append(rest[..<end])
            if !partial.isEmpty { lines.append(partial) }
            partial = Data()
            rest = rest[(end + 1)...]
        }
        partial.append(rest)
        return lines
    }
}

/// The players this app shows. All others are ignored. The values are bundle identifiers.
public enum Player: String, CaseIterable, Sendable {
    case music = "com.apple.Music"
    case spotify = "com.spotify.client"
}

/// What the adapter last reported about one player. Key names: README of mediaremote-adapter at the pinned commit.
struct AdapterState {
    private var fields: [String: Any] = [:]
    private var artwork: (encoded: String, data: Data?)?
    /// When `playing` last changed.
    private var switchedAt = Date.distantPast

    /// nil for an app that is not shown, and when nothing plays.
    var player: Player? { (fields["bundleIdentifier"] as? String).flatMap(Player.init) }
    var trackID: String? { Self.track(fields)?.id }
    var isPlaying: Bool { fields["playing"] as? Bool ?? false }
    var hasArtwork: Bool { fields["artworkData"] is String }

    /// One line of `stream`: a full state, or only the changes when `diff` is true.
    mutating func apply(line: Data, now: Date) throws {
        guard let object = try JSONSerialization.jsonObject(with: line) as? [String: Any],
              object["type"] as? String == "data", let payload = object["payload"] as? [String: Any]
        else { throw AdapterError.unreadable }
        set(object["diff"] as? Bool == true ? fields.merging(payload) { $1 } : payload, now: now)
    }

    /// The answer of `get --bundle-id`: one entry per matching player. Without artwork, the known one is kept for the same track.
    mutating func apply(list: Data, player: Player, now: Date) throws {
        guard let players = try JSONSerialization.jsonObject(with: list) as? [[String: Any]] else { throw AdapterError.unreadable }
        var new = players.first { $0["bundleIdentifier"] as? String == player.rawValue } ?? [:]
        if new["artworkData"] == nil, let encoded = fields["artworkData"], Self.track(new)?.id == Self.track(fields)?.id {
            new["artworkData"] = encoded
        }
        set(new, now: now)
    }

    private mutating func set(_ new: [String: Any], now: Date) {
        let old = fields
        // A key set to null has vanished.
        fields = new.filter { !($0.value is NSNull) }
        if fields["playing"] as? Bool != old["playing"] as? Bool { switchedAt = now }
        if let encoded = fields["artworkData"] as? String {
            // Decoding is skipped while the artwork stays the same.
            if artwork?.encoded != encoded { artwork = (encoded, Data(base64Encoded: encoded)) }
        } else { artwork = nil }
    }

    /// MediaRemote's number for a command, or nil when the player does not offer it now.
    func allows(_ command: Int) -> Bool {
        (fields["supportedCommands"] as? [[String: Any]] ?? []).contains { $0["id"] as? Int == command && $0["enabled"] as? Bool == true }
    }

    /// Another song, played or paused, or moved to another place.
    func hasChanged(since old: AdapterState) -> Bool {
        trackID != old.trackID || isPlaying != old.isPlaying || fields["elapsedTimeMicros"] as? Double != old.fields["elapsedTimeMicros"] as? Double
    }

    private static func track(_ fields: [String: Any]) -> Track? {
        func text(_ key: String) -> String? { (fields[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        guard let title = text("title"), let bundleID = text("bundleIdentifier") else { return nil }
        let duration = (fields["durationMicros"] as? Double).map { $0 / 1e6 }
        // Live streams report no duration, or zero.
        return Track(title: title, artist: text("artist"), album: text("album"), duration: duration.flatMap { $0 > 0 ? $0 : nil }, sourceBundleID: bundleID)
    }

    func snapshot(canControl: Bool, isRefused: Bool = false, now: Date) -> PlaybackSnapshot {
        guard let track = Self.track(fields) else { return .empty }
        let rate = fields["playbackRate"] as? Double ?? (isPlaying ? 1 : 0)
        var elapsed = (fields["elapsedTimeMicros"] as? Double ?? 0) / 1e6
        var measuredAt = (fields["timestampEpochMicros"] as? Double).map { Date(timeIntervalSince1970: $0 / 1e6) } ?? now
        // `playing` can turn false one update before the position follows. Until then, stop the old clock at that moment.
        if !isPlaying, rate > 0, measuredAt < switchedAt {
            elapsed += switchedAt.timeIntervalSince(measuredAt) * rate
            measuredAt = switchedAt
        }
        return PlaybackSnapshot(track: track, isPlaying: isPlaying, elapsed: elapsed, measuredAt: measuredAt, rate: isPlaying ? rate : 0,
                                artwork: artwork?.data, canControl: canControl, isRefused: isRefused)
    }
}
