import Foundation
import Synchronization

/// The parts of mediaremote-adapter that ship inside the app. The framework is loaded by Perl and never linked.
public struct AdapterFiles: Sendable {
    let script: URL, framework: URL, testClient: URL

    public init(script: URL, framework: URL, testClient: URL) {
        (self.script, self.framework, self.testClient) = (script, framework, testClient)
    }

    public init?(bundle: Bundle) {
        guard let script = bundle.url(forResource: "mediaremote-adapter", withExtension: "pl"),
              let framework = bundle.privateFrameworksURL?.appending(path: "MediaRemoteAdapter.framework") else { return nil }
        self.init(script: script, framework: framework, testClient: bundle.bundleURL.appending(path: "Contents/Helpers/MediaRemoteAdapterTestClient"))
    }

    static let perl = "/usr/bin/perl"
    func arguments(_ command: [String]) -> [String] { [script.path, framework.path] + command }
}

public enum AdapterError: Error, Equatable {
    /// The files are missing or the adapter's self-test failed.
    case notWorking(status: Int32)
    case failed(status: Int32, message: String)
    case unreadable
    /// The player does not offer this command now, or it has quit.
    case notAvailable
    /// The user does not let this app control the player.
    case refused
}

/// One short run: `get`, `send`, `seek` or `test`.
enum AdapterCommand {
    static func run(_ arguments: [String], timeout: TimeInterval = 10) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            // Reading a pipe blocks, so it gets a thread of its own.
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try runAndWait(arguments, timeout: timeout) })
            }
        }
    }

    private static func runAndWait(_ arguments: [String], timeout: TimeInterval) throws -> Data {
        let process = Process(), output = Pipe(), errors = Pipe()
        process.executableURL = URL(filePath: AdapterFiles.perl)
        process.arguments = arguments
        (process.standardInput, process.standardOutput, process.standardError) = (FileHandle.nullDevice, output, errors)
        try process.run()
        let pid = process.processIdentifier
        let overdue = DispatchWorkItem { kill(pid, SIGKILL) }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: overdue)
        // Read until the end before waiting: artwork is larger than a pipe holds.
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let message = errors.fileHandleForReading.readDataToEndOfFile()
        overdue.cancel()
        process.waitUntilExit()
        guard process.terminationStatus == 0, process.terminationReason == .exit else {
            throw AdapterError.failed(status: process.terminationStatus, message: String(decoding: message.prefix(300), as: UTF8.self))
        }
        return data
    }
}

/// The long-running `stream`.
final class AdapterStream: Sendable {
    enum Event: Sendable {
        case line(Data)
        case ended(status: Int32)
    }

    let events: AsyncStream<Event>
    private let lifeline: FileHandle

    /// Runs its arguments as a child and ends it when standard input closes. That happens when `stop` is called and
    /// also when this app quits, crashes or is killed, so the adapter can never be left behind.
    private static let guardian = """
    exec 3<&0
    "$@" 3<&- </dev/null & child=$!
    (read -r _ <&3; kill "$child") >/dev/null 2>&1 & watcher=$!
    exec 3<&-
    wait "$child"; status=$?
    kill "$watcher" 2>/dev/null
    exit $status
    """

    init(arguments: [String]) throws {
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", Self.guardian, "notchstage-adapter", AdapterFiles.perl] + arguments
        (process.standardInput, process.standardOutput, process.standardError) = (input, output, FileHandle.nullDevice)
        let (events, continuation) = AsyncStream.makeStream(of: Event.self)
        self.events = events
        lifeline = input.fileHandleForWriting
        let buffer = Mutex(LineBuffer())
        let ending = Mutex(false)
        // Called one at a time on a background queue.
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard data.isEmpty else {
                for line in buffer.withLock({ $0.append(data) }) { continuation.yield(.line(line)) }
                return
            }
            handle.readabilityHandler = nil
            guard ending.withLock({ ended in defer { ended = true }; return !ended }) else { return }
            process.waitUntilExit()
            continuation.yield(.ended(status: process.terminationStatus))
            continuation.finish()
        }
        try process.run()
    }

    func stop() { try? lifeline.close() }
    deinit { try? lifeline.close() }
}
