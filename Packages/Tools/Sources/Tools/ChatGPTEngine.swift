import AppKit
import Foundation

/// ChatGPT through the app server that OpenAI puts into the ChatGPT app for use by other programs, with the sign-in the user made there.
/// It may not run commands, read files or use the user's extensions, and the conversation is not saved.
actor ChatGPTEngine: ChatEngine {
    static let bundleIDs = ["com.openai.codex", "com.openai.chat"]

    static var program: URL? {
        let apps = bundleIDs.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)?.appending(path: "Contents/Resources/codex-cli/bin/codex").path(percentEncoded: false) }
        return LineProcess.firstProgram(apps + ["~/.local/bin/codex", "/opt/homebrew/bin/codex", "/usr/local/bin/codex"])
    }

    /// Everything that could act on this Mac, or that only costs time at the start.
    static let unwanted: Set<String> = [
        "apps", "browser_use", "browser_use_external", "browser_use_full_cdp_access", "computer_use", "in_app_browser", "in_app_local_automation", "plugins", "remote_plugin", "hooks",
        "image_generation", "goals", "tool_suggest", "view_image", "sleep_tool", "shell_tool", "unified_exec", "shell_snapshot", "code_mode_host", "skill_mcp_dependency_install",
        "external_agent_memory_import", "workspace_dependencies", "multi_agent", "multi_agent_v2",
    ]

    /// `features` is the list that the program prints. It refuses to start with a switch it does not know, and they change from version to version.
    static func arguments(features: String, settings: String) -> [String] {
        let known = Set(features.split(separator: "\n").compactMap { $0.split(separator: " ").first.map(String.init) })
        let servers = Set(settings.split(separator: "\n").compactMap { $0.firstMatch(of: /^\[mcp_servers\.("[^"]+"|[A-Za-z0-9_-]+)\]/).map { String($0.1) } })
        return (unwanted.intersection(known).sorted().map { "features.\($0)=false" } + servers.sorted().map { "mcp_servers.\($0).enabled=false" }).flatMap { ["-c", $0] } + ["app-server"]
    }

    private struct Request: Encodable {
        struct Parameters: Encodable {
            struct Client: Encodable { let name = "pinchkin", title = "Pinchkin", version = "1" }
            struct Input: Encodable { let type = "text", text: String }
            var clientInfo: Client?, refreshToken: Bool?
            var ephemeral: Bool?, sandbox: String?, approvalPolicy: String?, cwd: String?, baseInstructions: String?
            var threadId: String?, input: [Input]?, effort: String?
        }
        var id: Int?
        let method: String
        var params: Parameters?
    }

    private struct Refusal: Encodable {
        struct Reason: Encodable { let code = -32601, message = "Not available here" }
        let id: Line.Number, error = Reason()
    }

    struct Line: Decodable {
        enum Number: Codable, Hashable {
            case int(Int), text(String)
            init(from decoder: any Decoder) throws {
                let value = try decoder.singleValueContainer()
                if let number = try? value.decode(Int.self) { self = .int(number) } else { self = .text(try value.decode(String.self)) }
            }
            func encode(to encoder: any Encoder) throws {
                var value = encoder.singleValueContainer()
                switch self {
                case .int(let number): try value.encode(number)
                case .text(let text): try value.encode(text)
                }
            }
        }
        struct Named: Decodable { let id: String? }
        struct Reason: Decodable { let message: String? }
        struct Turn: Decodable { let status: String?, error: Reason? }
        struct Result: Decodable { let thread: Named?, account: Account?, requiresOpenaiAuth: Bool? }
        struct Account: Decodable { let type: String? }
        struct Parameters: Decodable { let delta: String?, itemId: String?, turn: Turn? }
        let id: Number?, method: String?, result: Result?, error: Reason?, params: Parameters?
    }

    private var process: LineProcess?
    private var starting: Task<String, any Error>?
    private var waiting: [Int: CheckedContinuation<Line, any Error>] = [:]
    private var feed: AsyncThrowingStream<String, any Error>.Continuation?
    private var count = 0, item: String?, isNew = true

    func prepare() async throws { _ = try await thread() }

    /// The conversation inside the program. Opening the chat and a quick first question share one start.
    private func thread() async throws -> String {
        if let starting { return try await starting.value }
        let task = Task { try await start() }
        starting = task
        do { return try await task.value } catch {
            close()
            throw error
        }
    }

    private func start() async throws -> String {
        guard let program = Self.program else { throw ChatProblem.missing }
        let settings = (try? String(contentsOf: .homeDirectory.appending(path: ".codex/config.toml"), encoding: .utf8)) ?? ""
        let process = try LineProcess(program, Self.arguments(features: String(decoding: await LineProcess.output(of: program, ["features", "list"]), as: UTF8.self), settings: settings))
        // Closed while the list was read.
        guard !Task.isCancelled else {
            process.end()
            throw CancellationError()
        }
        (self.process, isNew) = (process, true)
        Task {
            for await line in process.lines { if let line = try? JSONDecoder().decode(Line.self, from: line) { take(line) } }
            ended(process)
        }
        _ = try await ask("initialize", .init(clientInfo: .init()))
        try process.send(Request(method: "initialized"))
        let account = try await ask("account/read", .init(refreshToken: false)).result
        if let problem = Self.problem(account: account?.account?.type, needsSignIn: account?.requiresOpenaiAuth) { throw problem }
        let new = try await ask("thread/start", .init(ephemeral: true, sandbox: "read-only", approvalPolicy: "never", baseInstructions: ChatRules.manner))
        guard let id = new.result?.thread?.id else { throw ChatProblem.said("ChatGPT did not start") }
        return id
    }

    /// Only the ChatGPT account of the user, which every plan has, the free one too. With a key, or a service of another company, each question costs money.
    static func problem(account: String?, needsSignIn: Bool?) -> ChatProblem? {
        switch account {
        case "chatgpt": nil
        case nil where needsSignIn == true: .signedOut
        default: .costs
        }
    }

    private func ask(_ method: String, _ parameters: Request.Parameters) async throws -> Line {
        guard let process else { throw CancellationError() }
        count += 1
        let id = count
        let line = try await withCheckedThrowingContinuation { answer in
            waiting[id] = answer
            do { try process.send(Request(id: id, method: method, params: parameters)) } catch { waiting.removeValue(forKey: id)?.resume(throwing: error) }
        }
        if let error = line.error { throw ChatProblem.said(error.message ?? "ChatGPT did not answer") }
        return line
    }

    func answer(_ question: String, earlier: [ChatMessage]) async throws -> AsyncThrowingStream<String, any Error> {
        let thread = try await thread()
        let (answer, feed) = AsyncThrowingStream.makeStream(of: String.self)
        (self.feed, item) = (feed, nil)
        let text = isNew ? ChatRules.question(question, after: earlier) : question
        isNew = false
        _ = try await ask("turn/start", .init(threadId: thread, input: [.init(text: text)], effort: "low"))
        return answer
    }

    private func take(_ line: Line) {
        if let id = line.id, line.method != nil {
            // It asks for a permission or for a tool. Nothing of that kind is allowed here.
            try? process?.send(Refusal(id: id))
        } else if case .int(let id) = line.id {
            waiting.removeValue(forKey: id)?.resume(returning: line)
        } else if line.method == "item/agentMessage/delta", let text = line.params?.delta {
            if let item, item != line.params?.itemId { feed?.yield("\n\n") }
            item = line.params?.itemId
            feed?.yield(text)
        } else if line.method == "turn/completed" {
            if line.params?.turn?.status == "failed" { feed?.finish(throwing: ChatProblem.said(line.params?.turn?.error?.message ?? "ChatGPT did not answer")) } else { feed?.finish() }
            feed = nil
        }
    }

    private func ended(_ old: LineProcess) {
        guard old === process else { return }
        finish(ChatProblem.said("ChatGPT stopped"))
    }

    func close() { finish(nil) }

    private func finish(_ problem: ChatProblem?) {
        let old = process
        starting?.cancel()
        (process, starting) = (nil, nil)
        old?.end()
        waiting.values.forEach { $0.resume(throwing: problem ?? CancellationError()) }
        waiting = [:]
        feed?.finish(throwing: problem)
        feed = nil
    }
}
