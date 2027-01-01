import AppKit
import Core
import Observation

enum AppLink {
    @MainActor static func open(_ bundleID: String) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: app, configuration: .init()) { _, error in
            if let error { Log.tools.error("an app could not be opened: \((error as NSError).code)") }
        }
    }

    @MainActor static func open(page: String) { URL(string: page).map { _ = NSWorkspace.shared.open($0) } }
}

struct InstalledApp: Identifiable, Equatable, Sendable {
    /// The bundle id.
    let id: String
    let name: String
    let url: URL
}

/// The favourite apps, and all others to choose from.
@MainActor
@Observable
public final class LauncherStore {
    /// One row on the bench.
    static let limit = 9
    let settings: AppSettings
    private(set) var all: [InstalledApp] = []
    var query = ""
    /// The one that was just opened, for its jump.
    private(set) var launched: (id: String, count: Int) = ("", 0)

    var pinned: [String] { settings.pinnedApps }
    /// What is left to choose, by name.
    var found: [InstalledApp] {
        let text = query.trimmingCharacters(in: .whitespaces)
        return all.filter { !pinned.contains($0.id) && (text.isEmpty || $0.name.localizedStandardContains(text)) }
    }

    @ObservationIgnored private let open: (String) -> Void
    @ObservationIgnored private let folders: [URL]

    static let folders = [URL.applicationDirectory, URL(filePath: "/System/Applications"), URL.userDirectory.appending(path: NSUserName()).appending(path: "Applications")]

    public convenience init(settings: AppSettings) {
        self.init(settings: settings, folders: Self.folders, open: { AppLink.open($0) })
    }

    init(settings: AppSettings, folders: [URL], open: @escaping (String) -> Void) { (self.settings, self.folders, self.open) = (settings, folders, open) }

    func setInView(_ inView: Bool) {
        guard inView else { return query = "" }
        Task { [folders] in
            let found = await Self.look(in: folders)
            if found != all { all = found }
        }
    }

    func name(of id: String) -> String {
        all.first { $0.id == id }?.name ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.deletingPathExtension().lastPathComponent ?? id
    }

    @concurrent
    nonisolated static func look(in folders: [URL]) async -> [InstalledApp] {
        var found: [String: InstalledApp] = [:]
        func add(_ url: URL) {
            guard url.pathExtension == "app", let id = Bundle(url: url)?.bundleIdentifier, found[id] == nil else { return }
            found[id] = InstalledApp(id: id, name: FileManager.default.displayName(atPath: url.path(percentEncoded: false)).replacing(/\.app$/, with: ""), url: url)
        }
        for folder in folders {
            for entry in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? [] {
                if entry.pathExtension == "app" { add(entry) } else if entry.pathExtension.isEmpty {
                    // One level down, for folders such as Utilities.
                    for inner in (try? FileManager.default.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [] { add(inner) }
                }
            }
        }
        return found.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func perform(_ command: AppsCommand) {
        switch command {
        case .open(let place):
            guard pinned.indices.contains(place) else { return }
            launched = (pinned[place], launched.count + 1)
            open(pinned[place])
        case .pin(let place):
            guard found.indices.contains(place), pinned.count < Self.limit else { return }
            settings.pinnedApps.append(found[place].id)
        case .unpin(let place): if pinned.indices.contains(place) { settings.pinnedApps.remove(at: place) }
        }
    }
}
