import Core
import CoreGraphics
import Foundation
import Observation
import Transforms

/// One file on its way from one format to another.
struct ConvertJob: Identifiable, Equatable, Sendable {
    enum State: Equatable, Sendable { case waiting, working(Double), done(before: Int, after: Int), failed(String) }

    let id: UUID
    let name: String
    let format: ConvertFormat
    var state = State.waiting
    var isOver: Bool { switch state { case .done, .failed: true; default: false } }
}

@MainActor
@Observable
public final class ConvertStore {
    /// The newest first.
    private(set) var jobs: [ConvertJob] = []
    let tray: Tray
    var files: [TrayFile] { tray.files().filter { ConvertRules.kind(ofFile: $0.name) != nil } }
    /// From 0 to 1 over everything that is still on its way, or nil.
    var progress: Double? {
        let open = jobs.filter { !$0.isOver }
        guard !open.isEmpty else { return nil }
        return open.reduce(0) { sum, job in if case .working(let part) = job.state { sum + part } else { sum } } / Double(open.count)
    }

    @ObservationIgnored private var running: [UUID: Task<Void, Never>] = [:]
    /// The last one in the line. Files are converted one after the other, so the Mac stays usable.
    @ObservationIgnored private var last: Task<Void, Never>?
    private static let kept = 12

    public init(tray: Tray) { self.tray = tray }

    func perform(_ command: ConvertCommand) {
        switch command {
        case .start(let ids, let format):
            let all = tray.files()
            for file in ids.compactMap({ id in all.first { $0.id == id } }) where ConvertRules.formats(forFile: file.name).contains(format) { start(file, format) }
        case .cancel(let id):
            running.removeValue(forKey: id)?.cancel()
            jobs.removeAll { $0.id == id }
        case .pick: tray.pick { _ in }
        }
    }

    private func start(_ file: TrayFile, _ format: ConvertFormat) {
        let job = ConvertJob(id: UUID(), name: ConvertRules.name(file.name, as: format), format: format), before = last
        jobs.insert(job, at: 0)
        if jobs.count > Self.kept { jobs = jobs.enumerated().filter { $0.offset < Self.kept || !$0.element.isOver }.map(\.element) }
        let task = Task { [weak self] in
            await before?.value
            guard !Task.isCancelled else { return }
            self?.set(job.id, .working(0))
            let folder = FileManager.default.temporaryDirectory.appending(path: "convert-\(job.id.uuidString)")
            defer { try? FileManager.default.removeItem(at: folder) }
            do {
                let target = folder.appending(path: job.name)
                try await Self.work(file.url, to: target, in: folder, as: format) { part in Task { @MainActor in self?.advance(job.id, to: part) } }
                try Task.checkCancellation()
                let sizes = (Self.size(file.url), Self.size(target))
                guard let self else { return }
                set(job.id, await tray.add(target) ? .done(before: sizes.0, after: sizes.1) : .failed("The shelf is full"))
            } catch {
                guard !Task.isCancelled else { return }
                Log.tools.error("a file could not be converted: \((error as NSError).code)")
                self?.set(job.id, .failed(error as? ConvertError == .unreadable ? "This file cannot be read" : "This did not work"))
            }
            self?.running[job.id] = nil
        }
        (running[job.id], last) = (task, task)
    }

    @concurrent
    private nonisolated static func work(_ source: URL, to target: URL, in folder: URL, as format: ConvertFormat, progress: @escaping @Sendable (Double) -> Void) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if format == .mp4 { try await Converter.video(source, to: target, progress: progress) } else { try Converter.picture(source, to: target, as: format) }
    }

    private nonisolated static func size(_ url: URL) -> Int { (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }

    private func set(_ id: UUID, _ state: ConvertJob.State) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        jobs[index].state = state
    }

    /// Reports can arrive late and out of order.
    private func advance(_ id: UUID, to part: Double) {
        guard let job = jobs.first(where: { $0.id == id }), case .working(let old) = job.state, part > old else { return }
        set(id, .working(min(part, 1)))
    }

    func stop() { running.values.forEach { $0.cancel() } }
}
