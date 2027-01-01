import Core
import Foundation
import Observation

/// Looks for a newer version when the user asks, and installs it. Nothing happens by itself.
@MainActor
@Observable
public final class UpdateStore {
    public enum State: Equatable, Sendable {
        case idle, checking, upToDate
        case available(Release)
        case downloading(Release, Double)
        case installing(Release)
        case failed(UpdateError)
        /// This start is the first one after an update from the given version.
        case updated(from: String)
    }

    public private(set) var state = State.idle
    @ObservationIgnored public let feed: UpdateFeed?
    @ObservationIgnored private let build: Int
    @ObservationIgnored private let version: String
    @ObservationIgnored private let installer: Installer
    @ObservationIgnored private let quit: () -> Void
    @ObservationIgnored private var work: Task<Void, Never>?

    nonisolated static let updatedFromKey = "updatedFrom"

    /// `quit` must end the app. The new version opens after that.
    public convenience init(feed: UpdateFeed? = .standard, quit: @escaping () -> Void) {
        let bundle = Bundle.main
        self.init(feed: feed, build: (bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String).flatMap(Int.init) ?? 0, version: AppInfo.version,
                  app: bundle.bundleURL, identifier: bundle.bundleIdentifier ?? "", quit: quit)
        if let old = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)[Self.updatedFromKey] as? String { state = .updated(from: old) }
    }

    init(feed: UpdateFeed?, build: Int, version: String, app: URL, identifier: String, quit: @escaping () -> Void) {
        (self.feed, self.build, self.version, self.quit) = (feed, build, version, quit)
        installer = Installer(app: app, identifier: identifier)
    }

    /// macOS ties permissions to the signature. Without a certificate it changes with every version.
    @ObservationIgnored public private(set) lazy var keepsPermissions = Installer.hasCertificate(installer.app)

    public var isBusy: Bool {
        switch state {
        case .checking, .downloading, .installing: true
        case .idle, .upToDate, .available, .failed, .updated: false
        }
    }

    public func check() {
        guard !isBusy else { return }
        state = .checking
        work = Task {
            do {
                guard let release = try await feed?.latest() else { throw UpdateError.nothingPublished }
                // An older version is never offered, even if somebody puts back an old feed.
                guard release.build > build else { return state = .upToDate }
                let system = ProcessInfo.processInfo.operatingSystemVersion
                state = release.runs(on: system) ? .available(release) : .failed(.needsNewerSystem(release.minimumSystem))
            } catch { fail(error) }
        }
    }

    public func install() {
        guard case .available(let release) = state, let feed else { return }
        state = .downloading(release, 0)
        work = Task {
            let folder = FileManager.default.temporaryDirectory.appending(path: "update-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: folder) }
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let image = try await feed.download(release, into: folder) { part in Task { @MainActor in self.progress(part) } }
                state = .installing(release)
                try await installer.install(image, of: release)
                try installer.reopen(updatedFrom: version)
            } catch { return fail(error) }
            try? FileManager.default.removeItem(at: folder)
            quit()
        }
    }

    private func progress(_ part: Double) {
        // Reports can arrive after the download has ended.
        if case .downloading(let release, _) = state { state = .downloading(release, part) }
    }

    private func fail(_ error: any Error) {
        let known = error as? UpdateError ?? .failed(error.localizedDescription)
        Log.updates.error("update: \(String(describing: known), privacy: .public)")
        state = .failed(known)
    }

    #if DEBUG
    /// Waits for the running step, in tests.
    func finish() async { await work?.value }
    /// For the pictures of the settings probe.
    public func pretend(_ state: State) { self.state = state }
    #endif
}
