import Core
import Darwin
import Foundation
import Synchronization

/// The line between the helper that an agent starts and the running app: a socket in a folder that only this user can open.
enum AgentWire {
    static let limit = 4 << 20

    static var socket: URL {
        let folder = URL.applicationSupportDirectory.appending(path: AppInfo.logSubsystem)
        #if DEBUG
        // Tests and probes must not meet the app that the user has running.
        if let other = ProcessInfo.processInfo.environment["NOTCH_AGENT_SOCKET"] { return URL(filePath: other) }
        #endif
        return folder.appending(path: "agents.socket")
    }

    static func address(_ path: URL) -> sockaddr_un? {
        var address = sockaddr_un()
        let bytes = Array(path.path(percentEncoded: false).utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return address
    }

    static func with<Result>(_ address: sockaddr_un, _ act: (UnsafePointer<sockaddr>, socklen_t) -> Result) -> Result {
        withUnsafePointer(to: address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { act($0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    }

    static func write(_ data: Data, to file: Int32) -> Bool {
        data.withUnsafeBytes { bytes in
            var done = 0
            while done < bytes.count {
                let count = Darwin.write(file, bytes.baseAddress! + done, bytes.count - done)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { return false }
                done += count
            }
            return true
        }
    }

    /// nil if the other side ends too early.
    static func read(_ count: Int, from file: Int32) -> Data? {
        var data = Data(count: count), done = 0
        while done < count {
            let new = data.withUnsafeMutableBytes { Darwin.read(file, $0.baseAddress! + done, count - done) }
            if new < 0, errno == EINTR { continue }
            guard new > 0 else { return nil }
            done += new
        }
        return data
    }

    static func readAll(from file: Int32) -> Data {
        var data = Data(), part = [UInt8](repeating: 0, count: 65_536)
        while data.count <= limit {
            let count = Darwin.read(file, &part, part.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { break }
            data.append(contentsOf: part[0..<count])
        }
        return data
    }

    /// The name of the agent, a line break, and the event as the agent has written it. In front of it the length.
    static func pack(_ agent: CodingAgent, _ event: Data) -> Data {
        let text = Data((agent.rawValue + "\n").utf8) + event
        return withUnsafeBytes(of: UInt32(text.count).bigEndian) { Data($0) } + text
    }

    static func unpack(_ text: Data) -> (CodingAgent, Data)? {
        guard let end = text.firstIndex(of: UInt8(ascii: "\n")), let agent = String(data: text[..<end], encoding: .utf8).flatMap(CodingAgent.init) else { return nil }
        return (agent, Data(text[text.index(after: end)...]))
    }
}

/// What runs when an agent starts this app as its helper. It ends without an answer whenever something is not as expected,
/// and the agent then asks in its own window.
public enum AgentHelper {
    /// nil in normal use.
    public static func agent(in arguments: [String]) -> CodingAgent? {
        guard let place = arguments.firstIndex(of: AgentLink.argument), arguments.indices.contains(place + 1) else { return nil }
        return CodingAgent(rawValue: arguments[place + 1])
    }

    public static func run(_ agent: CodingAgent) -> Never {
        let answer = ask(agent, AgentWire.readAll(from: STDIN_FILENO), at: AgentWire.socket) ?? AgentRequest.reply(.askThere, to: agent)
        _ = AgentWire.write(Data(answer.utf8), to: STDOUT_FILENO)
        exit(0)
    }

    static func ask(_ agent: CodingAgent, _ event: Data, at path: URL) -> String? {
        guard event.count <= AgentWire.limit, let address = AgentWire.address(path) else { return nil }
        let line = socket(AF_UNIX, SOCK_STREAM, 0)
        guard line >= 0 else { return nil }
        defer { close(line) }
        var on: Int32 = 1, wait = timeval(tv_sec: AgentLink.patience - 5, tv_usec: 0)
        setsockopt(line, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(line, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        // Fails at once when the app is not running.
        guard AgentWire.with(address, { connect(line, $0, $1) }) == 0, AgentWire.write(AgentWire.pack(agent, event), to: line) else { return nil }
        let answer = AgentWire.readAll(from: line)
        return answer.isEmpty ? nil : String(data: answer, encoding: .utf8)
    }
}

/// Takes requests while the app runs, and keeps each line open until there is an answer.
final class AgentServer: Sendable {
    enum Event: Sendable {
        case asked(AgentRequest)
        /// The agent does not wait any more: answered in its own window, or ended.
        case gone(UUID)
    }

    let events: AsyncStream<Event>
    private let feed: AsyncStream<Event>.Continuation
    private let path: URL
    private let queue = DispatchQueue(label: "notch.agents")
    private struct Lines {
        var listener: (any DispatchSourceRead)?
        var open: [UUID: (agent: CodingAgent, watch: any DispatchSourceRead)] = [:]
    }
    // Only touched on `queue`.
    private nonisolated(unsafe) var lines = Lines()

    init(path: URL = AgentWire.socket) {
        self.path = path
        (events, feed) = AsyncStream.makeStream()
    }

    func start() { queue.async { self.listen() } }

    private func listen() {
        guard lines.listener == nil, let address = AgentWire.address(path) else { return }
        let folder = path.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = path.path(percentEncoded: false)
        // Left behind by a run that ended suddenly. Only a socket is removed, never a file.
        var old = stat()
        if lstat(name, &old) == 0 {
            guard old.st_mode & S_IFMT == S_IFSOCK else { return }
            unlink(name)
        }
        let line = socket(AF_UNIX, SOCK_STREAM, 0)
        guard line >= 0 else { return }
        // Nobody can connect before `listen`, so nobody else ever reaches it. Not with `umask`: it counts for the whole app,
        // and a folder that another thread makes at that moment could not be written to.
        guard AgentWire.with(address, { bind(line, $0, $1) }) == 0, chmod(name, 0o600) == 0, Darwin.listen(line, 8) == 0 else {
            Log.tools.error("no line for coding agents: \(errno)")
            close(line)
            return
        }
        _ = fcntl(line, F_SETFD, FD_CLOEXEC)
        let source = DispatchSource.makeReadSource(fileDescriptor: line, queue: queue)
        source.setEventHandler { [weak self] in self?.accept(line) }
        source.setCancelHandler { close(line) }
        source.resume()
        lines.listener = source
    }

    private func accept(_ listener: Int32) {
        let line = Darwin.accept(listener, nil, nil)
        guard line >= 0 else { return }
        var user = uid_t(), group = gid_t(), on: Int32 = 1, wait = timeval(tv_sec: 2, tv_usec: 0)
        guard getpeereid(line, &user, &group) == 0, user == getuid() else { close(line); return }
        _ = fcntl(line, F_SETFD, FD_CLOEXEC)
        setsockopt(line, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(line, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        guard let head = AgentWire.read(4, from: line) else { close(line); return }
        let count = head.reduce(0) { $0 << 8 | Int($1) }
        guard count > 0, count <= AgentWire.limit, let text = AgentWire.read(count, from: line), let (agent, event) = AgentWire.unpack(text),
              let request = AgentRequest(agent: agent, event: event) else { close(line); return }
        // The helper sends nothing more. If this line can be read again, it has ended.
        let watch = DispatchSource.makeReadSource(fileDescriptor: line, queue: queue)
        watch.setEventHandler { [weak self] in self?.end(request.id) }
        watch.setCancelHandler { close(line) }
        lines.open[request.id] = (agent, watch)
        watch.resume()
        feed.yield(.asked(request))
    }

    private func end(_ id: UUID) {
        guard let line = lines.open.removeValue(forKey: id) else { return }
        line.watch.cancel()
        feed.yield(.gone(id))
    }

    func answer(_ id: UUID, _ answer: AgentAnswer) {
        queue.async { [self] in
            guard let line = lines.open.removeValue(forKey: id) else { return }
            _ = AgentWire.write(Data(AgentRequest.reply(answer, to: line.agent).utf8), to: Int32(line.watch.handle))
            line.watch.cancel()
        }
    }

    /// Everything that waits is asked in the agent's own window.
    func stop() {
        queue.sync {
            lines.open.values.forEach { $0.watch.cancel() }
            lines.open = [:]
            guard let listener = lines.listener else { return }
            listener.cancel()
            lines.listener = nil
            unlink(path.path(percentEncoded: false))
        }
    }
}
