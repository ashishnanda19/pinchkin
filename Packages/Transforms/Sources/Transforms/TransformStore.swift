import Core
import Foundation
import Observation

/// What the Transform window shows, and the work behind it. Pictures are made ready while the user is still choosing, so the size that
/// shows is the real one and not a guess.
@MainActor
@Observable
public final class TransformStore {
    enum Phase: Equatable {
        case choosing
        case working(Double)
        case done([TransformOutcome], undoNames: [UUID: String]?)
    }

    /// The names of changed files with the old ones, for "Undo".
    private(set) var phase = Phase.choosing
    private(set) var chosen: [UUID] = []
    var kind = TransformKind.compress { didSet { if kind != oldValue { changed() } } }
    var options = TransformOptions() { didSet { if options != oldValue { changed() } } }
    /// The sizes of the files themselves.
    private(set) var sizes: [UUID: Int] = [:]
    /// What the present choice comes to. nil while it is not known.
    private(set) var ready: [TransformOutcome]?
    private(set) var isPreparing = false
    private(set) var presets: [TransformPreset]
    /// Which of them is in use.
    private(set) var preset: UUID?

    @ObservationIgnored let tray: Tray
    @ObservationIgnored private let settings: AppSettings
    /// Tells the shelf about work without a window. nil when it is over.
    @ObservationIgnored private let onWorking: (String?) -> Void
    @ObservationIgnored private let onMessage: (String) -> Void
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var measuring: Task<Void, Never>?
    @ObservationIgnored private var readyFolder: URL?
    @ObservationIgnored private let root = FileManager.default.temporaryDirectory.appending(path: "transform-\(UUID().uuidString)")

    public init(tray: Tray, settings: AppSettings, onWorking: @escaping (String?) -> Void, onMessage: @escaping (String) -> Void) {
        (self.tray, self.settings, self.onWorking, self.onMessage) = (tray, settings, onWorking, onMessage)
        let own = settings.transformPresets.flatMap { try? JSONDecoder().decode([TransformPreset].self, from: $0) } ?? []
        presets = TransformPreset.builtIn + own
    }

    // MARK: Files

    var files: [TrayFile] {
        let all = tray.files()
        return chosen.compactMap { id in all.first { $0.id == id } }
    }

    /// Those that the present kind can take.
    var fitting: [TrayFile] { files.filter { kind.takes(file: $0.name) } }
    /// Everything on the shelf that could still be added.
    var others: [TrayFile] { tray.files().filter { !chosen.contains($0.id) } }
    var total: Int { files.reduce(0) { $0 + (sizes[$1.id] ?? 0) } }
    func takes(_ kind: TransformKind) -> Bool { files.contains { kind.takes(file: $0.name) } }

    func open(_ ids: [UUID], _ wanted: TransformKind?) {
        cancel()
        phase = .choosing
        chosen = ids
        let fits = TransformKind.allCases.filter(takes)
        kind = wanted.flatMap { fits.contains($0) ? $0 : nil } ?? (fits.contains(kind) ? kind : fits.first ?? .zip)
        if let first = files.first {
            let stem = (first.name as NSString).deletingPathExtension
            (options.zipName, options.pdfName) = (files.count == 1 ? stem : "Archive", files.count == 1 ? stem : "Combined")
            // Nothing can become what it is already.
            if !formats.contains(options.target), let other = formats.first { options.target = other }
        }
        changed()
    }

    func add(_ id: UUID) { chosen.append(id); changed() }

    func pick() {
        tray.pick { [weak self] ids in
            guard let self, phase == .choosing else { return }
            chosen += ids.filter { !self.chosen.contains($0) }
            changed()
        }
    }

    func remove(_ id: UUID) {
        chosen.removeAll { $0 == id }
        if !takes(kind), let other = TransformKind.allCases.first(where: takes) { kind = other }
        changed()
    }

    /// What the files can be converted into.
    var formats: [ConvertFormat] {
        let able = files.map { Set(ConvertRules.formats(forFile: $0.name)) }.reduce(Set()) { $0.union($1) }
        return ConvertFormat.allCases.filter(able.contains)
    }

    var hasVideo: Bool { fitting.contains { ConvertRules.kind(ofFile: $0.name) == .video } }
    var hasPicture: Bool { fitting.contains { ConvertRules.kind(ofFile: $0.name) == .picture } }

    // MARK: Presets

    func use(_ chosen: TransformPreset) {
        let place = options.place
        (kind, options) = (chosen.kind, chosen.options)
        options.place = place
        preset = chosen.id
    }

    func savePreset(named name: String) {
        let text = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let new = TransformPreset(name: String(text.prefix(40)), kind: kind, options: options)
        presets.append(new)
        preset = new.id
        store()
    }

    func removePreset(_ id: UUID) {
        presets.removeAll { $0.id == id && !$0.isBuiltIn }
        store()
    }

    private func store() { settings.transformPresets = try? JSONEncoder().encode(presets.filter { !$0.isBuiltIn }) }

    // MARK: Work

    /// Films, cut-outs and everything that makes one file out of many is only made when asked for.
    private var canPrepare: Bool { [.compress, .convert, .resize, .clean, .rotate].contains(kind) && !hasVideo && total < 400_000_000 }

    private func changed() {
        if let preset, let used = presets.first(where: { $0.id == preset }) {
            var same = options
            same.place = used.options.place
            if same != used.options || kind != used.kind { self.preset = nil }
        }
        guard phase == .choosing else { return }
        cancel()
        let pieces = files.map { ($0.id, $0.url) }
        measuring?.cancel()
        measuring = Task { [weak self] in
            let sizes = await Self.measure(pieces)
            guard !Task.isCancelled, let self else { return }
            self.sizes = sizes
            prepare()
        }
    }

    @concurrent
    private nonisolated static func measure(_ pieces: [(UUID, URL)]) async -> [UUID: Int] { Dictionary(pieces.map { ($0.0, TransformEngine.size($0.1)) }) { $1 } }

    private func prepare() {
        guard canPrepare, !fitting.isEmpty else { return }
        let (kind, options, pieces, folder) = (kind, options, pieces(fitting), root.appending(path: UUID().uuidString))
        isPreparing = true
        task = Task { [weak self] in
            // A slider sends a new value with every step.
            do { try await Task.sleep(for: .milliseconds(220)) } catch { return }
            guard let outcomes = try? await TransformEngine.run(kind, options, on: pieces, in: folder, progress: { _ in }), !Task.isCancelled, let self else {
                try? FileManager.default.removeItem(at: folder)
                return
            }
            (ready, readyFolder, isPreparing) = (outcomes, folder, false)
        }
    }

    private func pieces(_ files: [TrayFile]) -> [TransformPiece] { files.map { TransformPiece(id: $0.id, name: $0.name, url: $0.url) } }

    private func cancel() {
        task?.cancel()
        task = nil
        if let readyFolder { try? FileManager.default.removeItem(at: readyFolder) }
        (ready, readyFolder, isPreparing) = (nil, nil, false)
    }

    /// Does what the window is set to. What is ready is used as it is.
    func start() {
        guard phase == .choosing, !fitting.isEmpty else { return }
        if kind == .rename { return rename() }
        let (kind, options, files, prepared, preparedFolder) = (kind, options, fitting, ready, readyFolder)
        (ready, readyFolder) = (nil, nil)
        let waiting = prepared == nil ? task : nil
        phase = .working(prepared == nil ? 0 : 1)
        // What is being made ready at this moment is made anew with a progress that shows.
        waiting?.cancel()
        isPreparing = false
        let folder = preparedFolder ?? root.appending(path: UUID().uuidString), pieces = pieces(files)
        task = Task { [weak self] in
            defer { try? FileManager.default.removeItem(at: folder) }
            var outcomes: [TransformOutcome]
            if let prepared { outcomes = prepared } else {
                guard let made = try? await TransformEngine.run(kind, options, on: pieces, in: folder, progress: { part in Task { @MainActor in self?.advance(to: part) } }) else { return }
                outcomes = made
            }
            guard let self, !Task.isCancelled else { return }
            outcomes = await deliver(outcomes, of: files, to: options.place)
            phase = .done(outcomes, undoNames: nil)
        }
    }

    private func advance(to part: Double) { if case .working(let old) = phase, part > old { phase = .working(part) } }

    /// Onto the shelf, or next to the original. Nothing is ever overwritten.
    private func deliver(_ outcomes: [TransformOutcome], of files: [TrayFile], to place: TransformOptions.Place) async -> [TransformOutcome] {
        var delivered: [TransformOutcome] = []
        for var outcome in outcomes {
            if case .made(let url) = outcome.state {
                let original = files.first { outcome.sources.contains($0.id) && $0.isOriginal }
                if place == .beside, let original {
                    do { outcome.state = .made(try await Self.move(url, beside: original.url)) } catch {
                        Log.tools.error("a result could not be saved beside its original: \((error as NSError).code)")
                        outcome.state = await tray.add(url) ? .made(url) : .failed("This could not be saved")
                    }
                } else if !(await tray.add(url)) { outcome.state = .failed("The shelf is full") }
            }
            delivered.append(outcome)
        }
        return delivered
    }

    @concurrent
    private nonisolated static func move(_ url: URL, beside original: URL) async throws -> URL {
        let folder = original.deletingLastPathComponent()
        let name = TransformNames.free(url.deletingPathExtension().lastPathComponent, ending: url.pathExtension) { !FileManager.default.fileExists(atPath: folder.appending(path: $0).path) }
        let target = folder.appending(path: name)
        try FileManager.default.moveItem(at: url, to: target)
        return target
    }

    private func rename() {
        let files = fitting, names = TransformNames.renamed(files.map(\.name), options)
        phase = .working(0)
        task = Task { [weak self] in
            guard let self else { return }
            let failed = Set(await tray.rename(Dictionary(uniqueKeysWithValues: zip(files.map(\.id), names))))
            let outcomes = zip(files, names).map { file, name in
                TransformOutcome(sources: [file.id], name: name, before: 0, state: failed.contains(file.name) ? .failed("This file could not be renamed") : .made(file.url))
            }
            phase = .done(outcomes, undoNames: Dictionary(uniqueKeysWithValues: files.filter { !failed.contains($0.name) }.map { ($0.id, $0.name) }))
        }
    }

    func undoNames() {
        guard case .done(_, let names?) = phase else { return }
        Task {
            _ = await tray.rename(names)
            phase = .choosing
            changed()
        }
    }

    /// Back to the choice with the same files.
    func again() {
        phase = .choosing
        changed()
    }

    /// Without the window. Everything else can go on meanwhile.
    public func now(_ ids: [UUID], _ kind: TransformKind) {
        let all = tray.files(), files = ids.compactMap { id in all.first { $0.id == id } }.filter { kind.takes(file: $0.name) }
        guard let first = files.first else { return }
        var options = TransformOptions()
        options.zipName = files.count == 1 ? (first.name as NSString).deletingPathExtension : "Archive"
        let folder = root.appending(path: UUID().uuidString), pieces = pieces(files)
        onWorking(kind == .zip ? "Making the archive…" : kind == .cutout ? "Removing the background…" : "Working…")
        Task {
            defer { try? FileManager.default.removeItem(at: folder) }
            let made = (try? await TransformEngine.run(kind, options, on: pieces, in: folder, progress: { _ in })) ?? [], outcomes = await deliver(made, of: files, to: .shelf)
            onWorking(nil)
            let failed = outcomes.compactMap { if case .failed(let text) = $0.state { text } else { nil } }
            if let text = failed.first { onMessage(failed.count < outcomes.count ? "\(text): \(failed.count) of \(outcomes.count)" : text) }
        }
    }

    public func close() {
        cancel()
        measuring?.cancel()
        (chosen, sizes, phase) = ([], [:], .choosing)
        try? FileManager.default.removeItem(at: root)
    }
}
