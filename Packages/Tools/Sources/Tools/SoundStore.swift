import AppKit
import Core
import Observation

/// The volume of each app that plays. It counts as long as this app runs; then every app sounds as before.
@MainActor
@Observable
public final class SoundStore {
    struct Row: Equatable, Identifiable {
        /// For actions, because they are logged and the name of an app would tell what the user does.
        let id: Int
        let bundleID: String
        let name: String
        var isPlaying: Bool
        /// 0 to 1.
        var volume = 1.0
        /// What it goes back to after it was silenced.
        var before: Double?
        var problem: SoundProblem?
    }

    /// In the order in which they were first heard.
    private(set) var rows: [Row] = []
    private(set) var hasLooked = false
    var playing: [Row] { rows.filter(\.isPlaying) }
    /// Whether any app is softer than usual.
    var isChanged: Bool { rows.contains { $0.volume < 1 } }

    @ObservationIgnored private let source: any SoundSource
    @ObservationIgnored private let openSettings: @MainActor () -> Void
    @ObservationIgnored private var watching: Task<Void, Never>?
    @ObservationIgnored private var sending: Task<Void, Never>?
    @ObservationIgnored private var count = 0

    init(source: any SoundSource, openSettings: @escaping @MainActor () -> Void = SoundStore.openPrivacySettings) { (self.source, self.openSettings) = (source, openSettings) }
    public convenience init() { self.init(source: MacSound()) }

    /// At once, for the moment the app quits.
    public static func letGoNow() { MacSound.letGoNow() }

    func setInView(_ inView: Bool) {
        guard inView != (watching != nil) else { return }
        watching?.cancel()
        watching = nil
        guard inView else { return }
        watching = Task { [weak self] in
            while !Task.isCancelled {
                await self?.look()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func look() async {
        let apps = await source.apps(), problems = await source.problems()
        // An app that was closed and opened again keeps its volume, so its row only hides.
        var new = rows
        for index in new.indices {
            new[index].isPlaying = apps.first { $0.bundleID == new[index].bundleID }?.isPlaying ?? false
            new[index].problem = problems[new[index].bundleID]
        }
        for app in apps where app.isPlaying && !new.contains(where: { $0.bundleID == app.bundleID }) {
            count += 1
            new.append(Row(id: count, bundleID: app.bundleID, name: app.name, isPlaying: true))
        }
        new.removeAll { row in row.volume == 1 && !apps.contains { $0.bundleID == row.bundleID } }
        if new != rows { rows = new }
        if !hasLooked { hasLooked = true }
    }

    public func perform(_ command: SoundCommand) {
        switch command {
        case .set(let id, let volume): set(id, volume)
        case .mute(let id):
            guard let row = rows.first(where: { $0.id == id }) else { return }
            if row.volume > 0 {
                set(id, 0)
                change(id) { $0.before = row.volume }
            } else { set(id, row.before ?? 1) }
        case .reset: rows.forEach { set($0.id, 1) }
        case .openPrivacySettings: openSettings()
        }
    }

    private func set(_ id: Int, _ volume: Double) {
        // The last bit of the way is hard to hit with the pointer, and "left alone" is what is meant there.
        let volume = volume > 0.985 ? 1 : max(volume, 0)
        change(id) { ($0.volume, $0.before) = (volume, nil) }
        guard let bundleID = rows.first(where: { $0.id == id })?.bundleID else { return }
        // One after the other, so that the last one counts.
        sending = Task { [source, sending] in
            await sending?.value
            await source.set(volume, for: bundleID)
        }
    }

    private func change(_ id: Int, _ change: (inout Row) -> Void) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        change(&rows[index])
    }

    private static func openPrivacySettings() {
        // The name stands in the Privacy page of System Settings (macOS 27.2).
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture") { NSWorkspace.shared.open(url) }
    }

    // For the tests and probes only.
    func settled() async { await sending?.value }
}
