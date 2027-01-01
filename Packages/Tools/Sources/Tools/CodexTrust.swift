import AppKit
import Core
import Foundation

/// Codex runs an entry in its settings only after the user has trusted it there. Until then it skips the entry without a word.
enum CodexTrust: Equatable, Sendable {
    /// Not asked yet, or Codex gave no answer.
    case unknown
    case needed, given

    /// Asks Codex itself with its documented `hooks/list`, which changes nothing. About 0.1 s.
    @concurrent static func ask() async -> CodexTrust {
        guard let program = ChatGPTEngine.program, let process = try? LineProcess(program, ["app-server"]) else { return .unknown }
        defer { process.end() }
        let limit = Task {
            try await Task.sleep(for: .seconds(10))
            process.end()
        }
        defer { limit.cancel() }
        let folder = URL.cachesDirectory.path(percentEncoded: false)
        do {
            try process.send(Message(id: 1, method: "initialize", params: .init(clientInfo: .init())))
            for await line in process.lines {
                switch (try? JSONDecoder().decode(Numbered.self, from: line))?.id {
                case 1:
                    try process.send(Message(method: "initialized"))
                    try process.send(Message(id: 2, method: "hooks/list", params: .init(cwds: [folder])))
                case 2: return read(line)
                default: break
                }
            }
        } catch {}
        return .unknown
    }

    static func read(_ answer: Data) -> CodexTrust {
        struct Answer: Decodable {
            struct Result: Decodable { let data: [Folder] }
            struct Folder: Decodable { let hooks: [Hook] }
            struct Hook: Decodable { let eventName: String, command: String?, enabled: Bool?, trustStatus: String? }
            let result: Result
        }
        guard let all = try? JSONDecoder().decode(Answer.self, from: answer) else { return .unknown }
        let ours = all.result.data.flatMap(\.hooks).filter { $0.eventName == "permissionRequest" && $0.command?.contains("\(AgentLink.argument) \(CodingAgent.codex.rawValue)") == true }
        guard !ours.isEmpty else { return .unknown }
        return ours.contains { $0.enabled != false && ["trusted", "managed"].contains($0.trustStatus) } ? .given : .needed
    }

    private struct Numbered: Decodable { let id: Int? }
    private struct Message: Encodable {
        struct Parameters: Encodable {
            struct Client: Encodable { let name = "pinchkin", title = "Pinchkin", version = "1" }
            var clientInfo: Client?, cwds: [String]?
        }
        var id: Int?
        let method: String
        var params: Parameters?
    }

    // MARK: The window in which the user trusts it

    /// What the window runs. The user alone decides there; nothing is typed or confirmed for them.
    static func script(program: URL, folder: URL) -> String {
        func quoted(_ url: URL) -> String { "'" + url.path(percentEncoded: false).replacing("'", with: "'\\''") + "'" }
        return """
        #!/bin/zsh
        cd \(quoted(folder)) || exit 1
        clear
        print -r -- 'To let \(AppInfo.name) show the questions of Codex in the notch:'
        print -r -- '  1. If Codex asks about this folder first, go on. The folder is empty.'
        print -r -- '  2. Type /hooks and press Return.'
        print -r -- '  3. Under PermissionRequest, trust the entry with \(AppInfo.name).app.'
        print
        exec \(quoted(program))

        """
    }

    /// A `.command` file opens in Terminal, without a permission to control it.
    @MainActor static func openWindow() {
        guard let program = ChatGPTEngine.program else { return }
        let folder = URL.cachesDirectory.appending(path: "\(Bundle.main.bundleIdentifier ?? AppInfo.name)/Codex", directoryHint: .isDirectory)
        let empty = folder.appending(path: "Empty", directoryHint: .isDirectory), file = folder.appending(path: "Trust \(AppInfo.name) in Codex.command")
        do {
            try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
            try Data(script(program: program, folder: empty).utf8).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path(percentEncoded: false))
        } catch { return Log.tools.error("the window for Codex could not be prepared: \((error as NSError).code)") }
        if !NSWorkspace.shared.open(file) { Log.tools.error("the window for Codex did not open") }
    }
}
