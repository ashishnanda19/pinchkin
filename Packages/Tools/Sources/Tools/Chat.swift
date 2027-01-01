import AppKit
import Core
import Foundation
import Synchronization

/// One thing that was said.
struct ChatMessage: Identifiable, Equatable, Sendable {
    let id = UUID()
    let isMine: Bool
    var text: String
}

enum ChatProblem: Error, Equatable {
    /// The program that answers is not on this Mac.
    case missing
    case signedOut
    /// The plan of the user does not include the program that answers here.
    case free
    /// Each question would be paid for, with a key or an account for developers. It is never used.
    case costs
    /// In the words of the service, for example that a limit is reached.
    case said(String)
}

/// Gets answers from a program of the maker of the assistant, which runs on this Mac with the user's own sign-in.
/// This app never sees a password, a key or a token.
protocol ChatEngine: Actor {
    /// Starts the program, so that the first answer does not wait for it.
    func prepare() async throws
    /// The answer in pieces. `earlier` is given again if the program was started anew and knows nothing of it.
    func answer(_ question: String, earlier: [ChatMessage]) async throws -> AsyncThrowingStream<String, any Error>
    /// Ends the program, and with it an answer that is under way.
    func close()
}

enum ChatRules {
    static let longestQuestion = 100_000, longestHistory = 24_000
    static let manner = """
    You are chatting in a small panel at the top of the user's Mac screen. Answer directly and briefly, usually in one to four sentences. \
    Go longer only when asked. Plain text with light Markdown: bold, short lists, code blocks. No tables, no headings. \
    You cannot see the screen or any files. If you need something, ask the user to paste it.
    """

    static func question(_ draft: String, copy: String?) -> String {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let copy, !copy.isEmpty else { return String(text.prefix(longestQuestion)) }
        return String("\(text)\n\n\(copy)".prefix(longestQuestion))
    }

    /// The newest part of a conversation for a program that has just been started.
    static func question(_ text: String, after earlier: [ChatMessage]) -> String {
        guard !earlier.isEmpty else { return text }
        let lines = earlier.map { "\($0.isMine ? "User" : "You"): \($0.text)" }.joined(separator: "\n\n")
        return "Our conversation so far:\n\n\(lines.suffix(longestHistory))\n\nMy next message:\n\n\(text)"
    }
}

/// A program that is talked to in lines of JSON.
final class LineProcess: Sendable {
    let lines: AsyncStream<Data>
    private let process: Process
    private let input: FileHandle

    init(_ program: URL, _ arguments: [String]) throws {
        // An empty folder of our own, so the program finds no project and no files.
        let folder = URL.cachesDirectory.appending(path: "\(Bundle.main.bundleIdentifier ?? AppInfo.name)/Chat", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        process = Process()
        let stdin = Pipe(), stdout = Pipe()
        (process.executableURL, process.arguments, process.currentDirectoryURL) = (program, arguments, folder)
        process.environment = Self.environment
        (process.standardInput, process.standardOutput, process.standardError) = (stdin, stdout, FileHandle.nullDevice)
        input = stdin.fileHandleForWriting
        // Otherwise writing to a program that has just ended would end this app as well.
        _ = fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1)
        let (lines, feed) = AsyncStream.makeStream(of: Data.self)
        self.lines = lines
        let rest = Mutex(Data())
        stdout.fileHandleForReading.readabilityHandler = { handle in
            let new = handle.availableData
            guard !new.isEmpty else {
                handle.readabilityHandler = nil
                return feed.finish()
            }
            rest.withLock { rest in
                rest.append(new)
                while let end = rest.firstIndex(of: UInt8(ascii: "\n")) {
                    feed.yield(Data(rest[rest.startIndex..<end]))
                    rest = Data(rest[(end + 1)...])
                }
            }
        }
        try process.run()
    }

    /// Only what a program needs to find its own sign-in. A key for paid use that is set elsewhere on the Mac is not passed on.
    static var environment: [String: String] {
        ProcessInfo.processInfo.environment.filter { ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG"].contains($0.key) }.merging(["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]) { $1 }
    }

    func send(_ message: some Encodable) throws {
        try input.write(contentsOf: JSONEncoder().encode(message) + [UInt8(ascii: "\n")])
    }

    /// What a program prints, for a short question to it.
    @concurrent static func output(of program: URL, _ arguments: [String]) async -> Data {
        let process = Process(), output = Pipe()
        (process.executableURL, process.arguments, process.environment) = (program, arguments, environment)
        (process.standardInput, process.standardOutput, process.standardError) = (FileHandle.nullDevice, output, FileHandle.nullDevice)
        guard (try? process.run()) != nil else { return Data() }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return data
    }

    /// For a program that only answers once its input has ended.
    func closeInput() { try? input.close() }

    func end() {
        try? input.close()
        if process.isRunning { process.terminate() }
    }

    static func firstProgram(_ paths: [String]) -> URL? {
        paths.map { URL(filePath: NSString(string: $0).expandingTildeInPath) }.first { FileManager.default.isExecutableFile(atPath: $0.path(percentEncoded: false)) }
    }
}
