import Foundation

/// Claude through Claude Code, Anthropic's own program, unchanged and with the sign-in the user made there. Only with a plan
/// that includes it: nobody pays for a question here. Everyone else goes to the Claude app (`ClaudeApp`).
/// It gets no tool but searching the web: no files, no commands, none of the user's extensions. Nothing is saved on the disk.
actor ClaudeEngine: ChatEngine {
    static var program: URL? { LineProcess.firstProgram(["~/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]) }

    static let arguments = ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
                            "--safe-mode", "--restricted", "--strict-mcp-config", "--tools", "WebSearch", "--allowedTools", "WebSearch",
                            "--permission-prompts", "none", "--no-session-persistence", "--system-prompt", ChatRules.manner]

    private struct Question: Encodable {
        struct Message: Encodable { let role = "user", content: String }
        let type = "user", message: Message
    }

    /// The few fields that matter here. Everything else is skipped.
    struct Line: Decodable {
        struct Event: Decodable {
            struct Delta: Decodable { let type: String?, text: String? }
            let type: String, delta: Delta?
        }
        let type: String, event: Event?, is_error: Bool?, result: String?
    }

    /// The parts of `claude auth status` that tell who pays. The name and the address of the user are not read.
    private struct SignIn: Decodable { let loggedIn: Bool, authMethod: String?, apiProvider: String?, subscriptionType: String? }

    private var process: LineProcess?
    private var starting: Task<Void, any Error>?
    private var feed: AsyncThrowingStream<String, any Error>.Continuation?
    private var hasText = false, isNew = true

    static func problem(signIn: Data) -> ChatProblem? {
        guard let signIn = try? JSONDecoder().decode(SignIn.self, from: signIn) else { return .said("Claude Code did not say which plan it uses. Update Claude Code, then ask again.") }
        guard signIn.loggedIn else { return .signedOut }
        guard signIn.authMethod == "claude.ai", signIn.apiProvider ?? "firstParty" == "firstParty" else { return .costs }
        return [nil, "", "free"].contains(signIn.subscriptionType?.lowercased()) ? .free : nil
    }

    /// Opening the chat and a quick first question share one start.
    func prepare() async throws {
        guard process == nil else { return }
        if let starting { return try await starting.value }
        let task = Task { try await start() }
        starting = task
        defer { if starting == task { starting = nil } }
        try await task.value
    }

    private func start() async throws {
        guard let program = Self.program else { throw ChatProblem.missing }
        if let problem = Self.problem(signIn: await LineProcess.output(of: program, ["auth", "status"])) { throw problem }
        // Closed while it was asked.
        try Task.checkCancellation()
        let process = try LineProcess(program, Self.arguments)
        (self.process, isNew) = (process, true)
        Task {
            for await line in process.lines { if let line = try? JSONDecoder().decode(Line.self, from: line) { take(line) } }
            ended(process)
        }
    }

    func answer(_ question: String, earlier: [ChatMessage]) async throws -> AsyncThrowingStream<String, any Error> {
        try await prepare()
        let (answer, feed) = AsyncThrowingStream.makeStream(of: String.self)
        (self.feed, hasText) = (feed, false)
        try process?.send(Question(message: .init(content: isNew ? ChatRules.question(question, after: earlier) : question)))
        isNew = false
        return answer
    }

    private func take(_ line: Line) {
        switch line.type {
        case "stream_event":
            // After a search it goes on in a new message.
            if line.event?.type == "message_start", hasText { feed?.yield("\n\n") }
            guard line.event?.delta?.type == "text_delta", let text = line.event?.delta?.text else { return }
            hasText = true
            feed?.yield(text)
        case "result":
            if line.is_error == true { feed?.finish(throwing: Self.problem(line.result ?? "")) } else {
                if !hasText, let text = line.result { feed?.yield(text) }
                feed?.finish()
            }
            feed = nil
        default: break
        }
    }

    static func problem(_ text: String) -> ChatProblem { text.contains("/login") ? .signedOut : .said(text.isEmpty ? "Claude did not answer" : text) }

    private func ended(_ old: LineProcess) {
        guard old === process else { return }
        process = nil
        feed?.finish(throwing: ChatProblem.said("Claude Code stopped"))
        feed = nil
    }

    func close() {
        let old = process
        starting?.cancel()
        (process, starting) = (nil, nil)
        old?.end()
        feed?.finish()
        feed = nil
    }
}
