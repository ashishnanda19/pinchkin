import Core
import Foundation

/// Writes one entry into the hook settings of an agent, and takes it out again. Nothing else in the file is changed.
struct AgentLink: Sendable {
    enum State: Equatable, Sendable { case missing, off, on }
    enum Failure: Error, Equatable { case unreadable, unwritable }

    let home: URL
    /// The helper that the agent starts: this app itself.
    let program: URL

    static let argument = "--agent-hook"
    /// How long an agent waits for the helper. The helper itself gives up a little earlier.
    static let patience = 130

    private func folder(_ agent: CodingAgent) -> URL { home.appending(path: agent == .claude ? ".claude" : agent == .codex ? ".codex" : ".gemini") }

    func file(_ agent: CodingAgent) -> URL {
        switch agent {
        case .claude: folder(agent).appending(path: "settings.json")
        case .codex: folder(agent).appending(path: "hooks.json")
        case .antigravity: folder(agent).appending(path: "config/hooks.json")
        }
    }

    /// Does nothing when this app is gone, so a forgotten entry does no harm.
    func command(_ agent: CodingAgent) -> String {
        let path = "'" + program.path(percentEncoded: false).replacing("'", with: "'\\''") + "'"
        return "[ -x \(path) ] && \(path) \(Self.argument) \(agent.rawValue) || true"
    }

    /// Also finds an entry that another copy of this app has written.
    private func isOurs(_ group: KeptJSON, _ agent: CodingAgent) -> Bool {
        group["hooks"]?.items?.contains { $0["command"]?.stringValue?.contains("\(Self.argument) \(agent.rawValue)") == true } == true
    }

    /// Codex writes down there what the user trusts.
    func codexSettingsChanged() -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: folder(.codex).appending(path: "config.toml").path(percentEncoded: false)))?[.modificationDate] as? Date
    }

    func state(_ agent: CodingAgent) -> State {
        guard FileManager.default.fileExists(atPath: folder(agent).path(percentEncoded: false)) else { return .missing }
        guard let data = try? Data(contentsOf: file(agent)), let all = try? KeptJSON(data) else { return .off }
        return groups(in: all, agent).contains { isOurs($0, agent) } ? .on : .off
    }

    private func groups(in all: KeptJSON, _ agent: CodingAgent) -> [KeptJSON] {
        (agent == .antigravity ? all["pinchkin"]?["PreToolUse"] : all["hooks"]?["PermissionRequest"])?.items ?? []
    }

    func set(_ agent: CodingAgent, on isOn: Bool) throws {
        // The file can be a link into someone's collection of settings. The link has to stay.
        let file = file(agent).resolvingSymlinksInPath(), exists = FileManager.default.fileExists(atPath: file.path(percentEncoded: false))
        var all = KeptJSON.object([])
        if exists {
            guard let data = try? Data(contentsOf: file) else { throw Failure.unreadable }
            // An empty file is as good as none. Anything else that cannot be read is left alone.
            if !data.allSatisfy({ [0x20, 0x09, 0x0A, 0x0D].contains($0) }) {
                guard let read = try? KeptJSON(data), case .object = read else { throw Failure.unreadable }
                all = read
            }
        } else if !isOn { return }
        let hook = KeptJSON.object([("type", .string("command")), ("command", .string(command(agent))), ("timeout", .plain("\(Self.patience)"))])
        if agent == .antigravity {
            // It has no event for permissions. This one comes before every command, so only what can do harm is asked about.
            all["pinchkin"] = isOn ? .object([("PreToolUse", .list([.object([("matcher", .string("run_command|call_mcp_tool|mcp_.*")), ("hooks", .list([hook]))])]))]) : nil
        } else {
            var hooks = all["hooks"] ?? .object([])
            guard case .object = hooks else { throw Failure.unreadable }
            var kept = groups(in: all, agent).filter { !isOurs($0, agent) }
            if isOn { kept.append(.object([("hooks", .list([hook]))])) }
            hooks["PermissionRequest"] = kept.isEmpty ? nil : .list(kept)
            if case .object(let left) = hooks, left.isEmpty { all["hooks"] = nil } else { all["hooks"] = hooks }
        }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let rights = exists ? try FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false))[.posixPermissions] : nil
            try Data((all.text() + "\n").utf8).write(to: file, options: .atomic)
            if let rights { try FileManager.default.setAttributes([.posixPermissions: rights], ofItemAtPath: file.path(percentEncoded: false)) }
        } catch { throw Failure.unwritable }
    }
}
