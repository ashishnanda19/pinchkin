import Core
import Foundation
import Observation

/// Tells when files have come by AirDrop. macOS puts them into the Downloads folder and writes on each of them who brought it.
/// Only that note and the time are read, never what is in a file.
@MainActor
@Observable
public final class ArrivalWatcher {
    /// False if macOS does not let us look into the folder.
    public private(set) var isAllowed = true
    /// From then on nothing is missed.
    @ObservationIgnored private(set) var isWatching = false
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let onArrival: ([URL]) -> Void
    @ObservationIgnored private var watching: Task<Void, Never>?

    public init(folder: URL = .downloadsDirectory, onArrival: @escaping ([URL]) -> Void) { (self.folder, self.onArrival) = (folder, onArrival) }

    /// The first time macOS asks the user whether this app may see the Downloads folder.
    public func setOn(_ isOn: Bool) {
        watching?.cancel()
        watching = nil
        isWatching = false
        guard isOn else { return }
        watching = Task { [folder, weak self] in
            // Before the first look, so that a file that comes in between is noticed too.
            var changes = Self.changes(of: folder), start = await Self.look(into: folder)
            if start == nil { Log.shelf.error("the Downloads folder cannot be read") }
            // The user may still allow it in System Settings. Looking again does not ask again.
            while start == nil, self != nil, !Task.isCancelled {
                self?.isAllowed = false
                try? await Task.sleep(for: .seconds(5))
                changes = Self.changes(of: folder)
                start = await Self.look(into: folder)
            }
            guard let start, !Task.isCancelled else { return }
            self?.isAllowed = true
            self?.isWatching = true
            var known = Set(start.keys)
            for await _ in changes {
                // Several files come one after the other.
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled, let now = await Self.look(into: folder) else { continue }
                let new = now.filter { !known.contains($0.key) }.map(\.value)
                known = Set(now.keys)
                guard !new.isEmpty else { continue }
                let arrived = await Self.airDropped(new)
                guard !Task.isCancelled, !arrived.isEmpty else { continue }
                self?.onArrival(arrived)
            }
        }
    }

    /// Files by their number on the disk, which a new name does not change. nil if macOS refuses.
    @concurrent nonisolated private static func look(into folder: URL) async -> [UInt64: URL]? {
        guard let all = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) else { return nil }
        var found: [UInt64: URL] = [:]
        for url in all {
            var facts = stat()
            if lstat(url.path(percentEncoded: false), &facts) == 0 { found[facts.st_ino] = url }
        }
        return found
    }

    nonisolated private static func changes(of folder: URL) -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { feed in
            let file = open(folder.path(percentEncoded: false), O_EVTONLY)
            guard file >= 0 else { return feed.finish() }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: file, eventMask: .write, queue: .global(qos: .utility))
            source.setEventHandler { feed.yield() }
            source.setCancelHandler { close(file) }
            feed.onTermination = { _ in source.cancel() }
            source.activate()
        }
    }

    /// Those that AirDrop has brought, when they are complete. The note may come a moment after the file.
    @concurrent nonisolated private static func airDropped(_ files: [URL]) async -> [URL] {
        var open = files, arrived: [URL] = []
        for _ in 0..<8 where !open.isEmpty && !Task.isCancelled {
            let before = open.map(size)
            try? await Task.sleep(for: .milliseconds(200))
            for (url, size) in zip(open, before) where size == Self.size(url) {
                guard let note = note(on: url) else { continue }
                open.removeAll { $0 == url }
                if isAirDrop(note, now: .now) { arrived.append(url) }
            }
        }
        return files.filter(arrived.contains)
    }

    nonisolated private static func size(_ url: URL) -> Int64 {
        var facts = stat()
        return lstat(url.path(percentEncoded: false), &facts) == 0 ? facts.st_size : -1
    }

    nonisolated static let attribute = "com.apple.quarantine"

    nonisolated private static func note(on url: URL) -> String? {
        var bytes = [UInt8](repeating: 0, count: 512)
        let length = getxattr(url.path(percentEncoded: false), attribute, &bytes, bytes.count, 0, XATTR_NOFOLLOW)
        return length > 0 ? String(decoding: bytes.prefix(length), as: UTF8.self) : nil
    }

    /// The note is made of four parts: flags; seconds since 1970 as a hexadecimal number; the program; a number.
    /// AirDrop is the part of macOS called sharingd. An old file that someone puts into the folder has an old time.
    nonisolated static func isAirDrop(_ note: String, now: Date) -> Bool {
        let parts = note.split(separator: ";", omittingEmptySubsequences: false)
        guard parts.count >= 3, parts[2] == "sharingd", let time = TimeInterval(exactly: UInt64(parts[1], radix: 16) ?? 0) else { return false }
        return abs(now.timeIntervalSince1970 - time) < 3600
    }
}
