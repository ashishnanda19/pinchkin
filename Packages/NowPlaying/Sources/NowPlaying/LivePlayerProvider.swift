import AppKit
import Core
import Foundation

/// Live Apple Music and Spotify, through mediaremote-adapter. Other players are ignored.
///
/// `stream` reports only the app that macOS treats as the active player. While that is one of ours, updates are instant
/// and commands go through the adapter. While it is another app, such as a browser with a paused video, ours are read
/// every few seconds. The adapter would then send commands to the other app, so they go straight to our player instead.
public actor LivePlayerProvider: NowPlayingProvider {
    /// MediaRemote's command numbers, as listed in `supportedCommands` by Music on this Mac. Checked against the same list before use.
    private enum ID { static let play = 0, pause = 1, toggle = 2, next = 4, previous = 5, seek = 24 }

    /// Ends when music detection has failed for good.
    public nonisolated let snapshots: AsyncStream<PlaybackSnapshot>
    private let continuation: AsyncStream<PlaybackSnapshot>.Continuation
    private let files: AdapterFiles
    private let remote: any PlayerRemote
    private let pollInterval: Duration
    private let runningPlayers: @Sendable () -> [Player]

    private var stream: AdapterStream?
    private var reading: Task<Void, Never>?
    private var polling: Task<Void, Never>?
    private var isTested = false
    /// The active player, from `stream`.
    private var active = AdapterState()
    /// Our players, from `get`, while another app is active.
    private var background: [Player: AdapterState] = [:]
    /// The player on screen. With several paused ones, it stays.
    private var shown: Player?
    /// Players that the user does not let us control.
    private var refused: Set<Player> = []
    /// While macOS asks the user, more clicks must not pile up behind the question.
    private var isAsking = false
    private var artworkTries = (track: "", count: 0)
    private var last: PlaybackSnapshot?
    private var quickEnds = 0

    public init(files: AdapterFiles, remote: any PlayerRemote = AppleEventRemote(), pollInterval: Duration = .seconds(3), runningPlayers: @escaping @Sendable () -> [Player] = {
        Player.allCases.filter { !NSRunningApplication.runningApplications(withBundleIdentifier: $0.rawValue).isEmpty }
    }) {
        (snapshots, continuation) = AsyncStream.makeStream()
        (self.files, self.remote, self.pollInterval, self.runningPlayers) = (files, remote, pollInterval, runningPlayers)
    }

    // MARK: Life

    public func start() async throws {
        guard stream == nil else { return }
        do {
            if !isTested {
                _ = try await AdapterCommand.run(files.arguments([files.testClient.path, "test"]))
                isTested = true
            }
            try open()
        } catch {
            fail()
            if case .failed(let status, _) = error as? AdapterError { throw AdapterError.notWorking(status: status) }
            throw error
        }
    }

    /// Ends the child process and shows the music as paused. `start` continues, for example after sleep.
    public func stop() {
        reading?.cancel()
        polling?.cancel()
        stream?.stop()
        (reading, polling, stream) = (nil, nil, nil)
        (active, background) = (AdapterState(), [:])
        guard let last, last.isPlaying else { return }
        publish(PlaybackSnapshot(track: last.track, isPlaying: false, elapsed: last.position(at: .now), measuredAt: .now, rate: 0,
                                 artwork: last.artwork, canControl: false))
    }

    private func open() throws {
        let stream = try AdapterStream(arguments: files.arguments(["stream", "--micros"]))
        self.stream = stream
        let opened = ContinuousClock.now
        reading = Task { [weak self] in
            for await event in stream.events {
                guard !Task.isCancelled else { return }
                switch event {
                case .line(let line): await self?.receive(line)
                case .ended(let status): await self?.streamEnded(status: status, after: .now - opened)
                }
            }
        }
    }

    /// The adapter asks not to be restarted after an error. A clean end that we did not ask for, such as someone
    /// ending the process, is restarted, but not over and over.
    private func streamEnded(status: Int32, after life: Duration) async {
        stream = nil
        quickEnds = life < .seconds(10) ? quickEnds + 1 : 0
        guard status == 0, quickEnds < 3 else {
            Log.nowPlaying.error("adapter stopped with status \(status)")
            return fail()
        }
        try? await Task.sleep(for: .seconds(1))
        guard !Task.isCancelled, stream == nil else { return }
        do { try open() } catch { fail() }
    }

    private func fail() {
        stop()
        publish(.empty)
        continuation.finish()
    }

    // MARK: Reading

    private func receive(_ line: Data) {
        do { try active.apply(line: line, now: .now) } catch {
            Log.nowPlaying.error("unreadable line of \(line.count) bytes")
            return
        }
        if let player = active.player {
            polling?.cancel()
            (polling, background, shown) = (nil, [:], player)
            publish(active.snapshot(canControl: true, now: .now))
        } else if polling == nil { startPolling() }
    }

    private func startPolling() {
        polling?.cancel()
        polling = Task { [weak self, pollInterval] in
            while !Task.isCancelled {
                // Every player costs a process, so more of them are read less often.
                let count = await self?.poll() ?? 1
                do { try await Task.sleep(for: pollInterval * max(count, 1)) } catch { return }
            }
        }
    }

    /// Returns how many players were read.
    private func poll() async -> Int {
        let players = runningPlayers()
        background = background.filter { players.contains($0.key) }
        for player in players {
            await read(player, withArtwork: false)
            // The user may have changed it in System Settings.
            if !isAsking { note(await remote.access(to: player, asking: false), for: player) }
        }
        guard !Task.isCancelled, active.player == nil else { return players.count }
        guard let player = pick(), let id = background[player]?.trackID else {
            publish(.empty)
            return players.count
        }
        shown = player
        showBackground()
        // Artwork is large and can come late, so it is asked for separately and only a few times per track.
        guard background[player]?.hasArtwork != true else { return players.count }
        if artworkTries.track != id { artworkTries = (id, 0) }
        guard artworkTries.count < 3 else { return players.count }
        artworkTries.count += 1
        await read(player, withArtwork: true)
        // The player may have quit since the first read. The next round then picks another.
        guard !Task.isCancelled, active.player == nil, background[player]?.trackID != nil else { return players.count }
        showBackground()
        return players.count
    }

    /// The one that plays, or else the one already on screen.
    private func pick() -> Player? {
        let known = Player.allCases.filter { background[$0]?.trackID != nil }
        let playing = known.filter { background[$0]?.isPlaying == true }
        let choices = playing.isEmpty ? known : playing
        return choices.first { $0 == shown } ?? choices.first
    }

    private func showBackground() {
        guard let shown, let state = background[shown] else { return }
        publish(state.snapshot(canControl: !refused.contains(shown), isRefused: refused.contains(shown), now: .now))
    }

    private func note(_ access: PlayerAccess, for player: Player) {
        if access == .refused { refused.insert(player) } else { refused.remove(player) }
    }

    private func read(_ player: Player, withArtwork: Bool) async {
        let options = ["get", "--micros", "--bundle-id=\(player.rawValue)"] + (withArtwork ? [] : ["--no-artwork"])
        do {
            let list = try await AdapterCommand.run(files.arguments(options))
            // One of ours may have become active, or the Mac may be going to sleep, while this was running.
            guard !Task.isCancelled, active.player == nil else { return }
            try background[player, default: AdapterState()].apply(list: list, player: player, now: .now)
        } catch {
            Log.nowPlaying.error("reading \(player.rawValue, privacy: .public) failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func publish(_ new: PlaybackSnapshot) {
        // Most adapter lines change something we do not show.
        if let last, new.isSame(as: last) { return }
        last = new
        continuation.yield(new)
    }

    // MARK: Commands

    /// The first way that the player offers now. Not every player lists all three of play, pause and toggle.
    private func id(for command: PlaybackCommand) -> Int? {
        let ways = switch command {
        case .play: active.isPlaying ? [ID.play] : [ID.play, ID.toggle]
        case .pause: active.isPlaying ? [ID.pause, ID.toggle] : [ID.pause]
        case .togglePlayPause: [ID.toggle, active.isPlaying ? ID.pause : ID.play]
        case .next: [ID.next]
        case .previous: [ID.previous]
        }
        return ways.first(where: active.allows)
    }

    public func send(_ command: PlaybackCommand) async throws {
        guard active.player != nil else { return try await direct { [remote] in try await remote.send(command, to: $0) } }
        guard let id = id(for: command) else { throw AdapterError.notAvailable }
        _ = try await AdapterCommand.run(files.arguments(["send", String(id)]))
    }

    public func seek(to seconds: TimeInterval) async throws {
        guard let last, let track = last.track else { throw AdapterError.notAvailable }
        let target = min(max(seconds, 0), track.duration ?? .infinity)
        guard active.player != nil else { return try await direct { [remote] in try await remote.seek(to: target, in: $0) } }
        guard active.allows(ID.seek) else { throw AdapterError.notAvailable }
        // Shown at once, so the bar does not jump back while the player answers.
        publish(PlaybackSnapshot(track: track, isPlaying: last.isPlaying, elapsed: target, measuredAt: .now, rate: last.rate, artwork: last.artwork))
        do { _ = try await AdapterCommand.run(files.arguments(["seek", String(Int(target * 1e6))])) } catch {
            publish(active.snapshot(canControl: true, now: .now))
            throw error
        }
    }

    /// Controls the player on screen while another app is the active one.
    private func direct(_ action: (Player) async throws -> Void) async throws {
        guard stream != nil, !isAsking, let player = shown, background[player]?.trackID != nil else { throw AdapterError.notAvailable }
        isAsking = true
        let access = await remote.access(to: player, asking: true)
        isAsking = false
        note(access, for: player)
        guard access == .allowed else {
            if active.player == nil { showBackground() }
            throw access == .refused ? AdapterError.refused : .notAvailable
        }
        let before = background[player]
        try await action(player)
        // The next regular reading can be seconds away, so look until the change arrives. Playing usually makes our
        // player the active one, and then `stream` reports it.
        for delay in [80, 150, 300, 600] {
            try? await Task.sleep(for: .milliseconds(delay))
            guard stream != nil, active.player == nil else { return }
            await read(player, withArtwork: false)
            if let before, background[player]?.hasChanged(since: before) == true { break }
        }
        guard stream != nil, active.player == nil else { return }
        showBackground()
        // Reads the cover of a new song now.
        startPolling()
    }
}

extension PlaybackSnapshot {
    /// True when both show the same thing: positions may differ by rounding only.
    func isSame(as other: PlaybackSnapshot) -> Bool {
        let now = Date.now
        return track == other.track && isPlaying == other.isPlaying && rate == other.rate && canControl == other.canControl && isRefused == other.isRefused
            && abs(position(at: now) - other.position(at: now)) < 0.02 && artwork == other.artwork
    }
}
