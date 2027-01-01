import Core
import Foundation

/// How much of one allowance is left, and when it starts anew.
struct Limit: Equatable, Sendable {
    let name: String
    /// 0 to 1.
    let left: Double
    let resets: Date?

    init(name: String, left: Double, resets: Date?) { (self.name, self.left, self.resets) = (name, min(max(left, 0), 1), resets) }
}

enum LimitProblem: Error, Equatable { case signedOut, unreadable }

protocol LimitSource: Sendable {
    func isInstalled(_ agent: CodingAgent) -> Bool
    /// The shortest window first.
    func limits(of agent: CodingAgent) async throws -> [Limit]
}

/// What the three programs answer. Only the few fields that matter are read.
enum LimitAnswer {
    private struct Claude: Decodable {
        struct Report: Decodable { let rate_limits: Rates? }
        struct Rates: Decodable { let limits: [One]? }
        struct One: Decodable { let kind: String, group: String?, percent: Double?, resets_at: String? }
        let usage_report: Report?
    }

    /// nil for a line that says nothing about limits.
    static func claude(_ line: Data) -> [Limit]? {
        guard let report = (try? JSONDecoder().decode(Claude.self, from: line))?.usage_report else { return nil }
        // A weekly limit for one model only would look like the one for all.
        return (report.rate_limits?.limits ?? []).compactMap { one in
            guard let used = one.percent, one.kind == "session" || one.kind == "weekly_all" else { return nil }
            return Limit(name: one.kind == "session" ? "5 hours" : "Week", left: 1 - used / 100, resets: one.resets_at.flatMap(date))
        }
    }

    struct Codex: Decodable {
        struct Window: Decodable { let usedPercent: Double, windowDurationMins: Int?, resetsAt: Double? }
        struct Rates: Decodable { let primary: Window?, secondary: Window? }
        struct Result: Decodable { let rateLimits: Rates? }
        struct Reason: Decodable { let message: String? }
        let id: Int?, result: Result?, error: Reason?

        var limits: [Limit] {
            [result?.rateLimits?.primary, result?.rateLimits?.secondary].compactMap(\.self).sorted { ($0.windowDurationMins ?? .max) < ($1.windowDurationMins ?? .max) }
                .map { Limit(name: name(minutes: $0.windowDurationMins), left: 1 - $0.usedPercent / 100, resets: $0.resetsAt.map(Date.init(timeIntervalSince1970:))) }
        }
    }

    private struct Antigravity: Decodable {
        struct Command: Decodable { let data: Content? }
        struct Content: Decodable { let groups: [Group]? }
        struct Group: Decodable { let buckets: [Bucket]? }
        struct Bucket: Decodable { let window: String?, remaining_fraction: Double?, reset_time: String? }
        let command: Command?
    }

    /// Several groups of models can have the same window. The one with the least left counts.
    static func antigravity(_ answer: Data) -> [Limit]? {
        guard let groups = (try? JSONDecoder().decode(Antigravity.self, from: answer))?.command?.data?.groups else { return nil }
        let buckets = groups.flatMap { $0.buckets ?? [] }
        let found = Dictionary(grouping: buckets.filter { $0.remaining_fraction != nil }) { $0.window ?? "" }.compactMap { window, all in
            all.min { ($0.remaining_fraction ?? 1) < ($1.remaining_fraction ?? 1) }.map { (window, Limit(name: window == "weekly" ? "Week" : window.isEmpty ? "Limit" : window.capitalized, left: $0.remaining_fraction ?? 1, resets: $0.reset_time.flatMap(date))) }
        }
        return found.sorted { ($0.0 == "weekly" ? 1 : 0, $0.0) < ($1.0 == "weekly" ? 1 : 0, $1.0) }.map(\.1)
    }

    static func name(minutes: Int?) -> String {
        guard let minutes, minutes > 0 else { return "Limit" }
        if minutes == 7 * 1440 { return "Week" }
        if minutes >= 1440 { return minutes < 2880 ? "1 day" : "\(minutes / 1440) days" }
        return minutes < 60 ? "\(minutes) minutes" : minutes < 120 ? "1 hour" : "\(minutes / 60) hours"
    }

    static func date(_ text: String) -> Date? { try? Date(text, strategy: .iso8601) }
}

enum LimitText {
    static func left(_ limit: Limit) -> String { "\(SystemText.percent(limit.left)) left" }

    static func resets(_ date: Date?, now: Date) -> String {
        guard let date else { return "" }
        let minutes = Int((date.timeIntervalSince(now) / 60).rounded(.up))
        if minutes <= 0 { return "Resets now" }
        if minutes < 60 { return "Resets in \(minutes) min" }
        if minutes < 24 * 60 { return "Resets in \(minutes / 60) h" + (minutes % 60 == 0 ? "" : " \(minutes % 60) min") }
        return "Resets \(date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))"
    }
}

/// Asks the programs themselves, with the sign-in the user made there. Nobody's password or key is read,
/// and no question goes to a model, so it uses nothing up.
struct ProgramLimits: LimitSource {
    /// A program that hangs is ended.
    static let patience = Duration.seconds(25)

    private static func program(_ agent: CodingAgent) -> URL? {
        switch agent {
        case .claude: ClaudeEngine.program
        case .codex: ChatGPTEngine.program
        case .antigravity: LineProcess.firstProgram(["~/.local/bin/agy", "/opt/homebrew/bin/agy", "/usr/local/bin/agy"])
        }
    }

    func isInstalled(_ agent: CodingAgent) -> Bool { Self.program(agent) != nil }

    func limits(of agent: CodingAgent) async throws -> [Limit] {
        guard let program = Self.program(agent) else { throw LimitProblem.unreadable }
        switch agent {
        case .claude:
            return try await Self.read(program, ["-p", "/usage", "--output-format", "stream-json", "--verbose", "--safe-mode", "--no-session-persistence", "--strict-mcp-config"]) { line, _ in LimitAnswer.claude(line) }
        case .antigravity:
            return try await Self.read(program, ["usage", "--json"]) { line, _ in LimitAnswer.antigravity(line) }
        case .codex:
            return try await Self.read(program, ["app-server"], first: Call(id: 1, method: "initialize", params: .init(clientInfo: .init()))) { line, process in
                guard let answer = try? JSONDecoder().decode(LimitAnswer.Codex.self, from: line) else { return nil }
                if answer.id == 1 {
                    try process.send(Call(method: "initialized"))
                    try process.send(Call(id: 2, method: "account/rateLimits/read"))
                }
                guard answer.id == 2 else { return nil }
                if answer.error != nil { throw LimitProblem.signedOut }
                return answer.limits
            }
        }
    }

    private struct Call: Encodable {
        struct Parameters: Encodable {
            struct Client: Encodable { let name = "pinchkin", title = "Pinchkin", version = "1" }
            let clientInfo: Client
        }
        var id: Int?
        let method: String
        var params: Parameters?
    }

    /// Reads lines until one of them holds the answer.
    @concurrent private static func read(_ program: URL, _ arguments: [String], first: Call? = nil, _ find: (Data, LineProcess) throws -> [Limit]?) async throws -> [Limit] {
        let process = try LineProcess(program, arguments)
        // Without a question of ours it must not wait for one.
        if let first { try process.send(first) } else { process.closeInput() }
        let clock = Task {
            try await Task.sleep(for: patience)
            process.end()
        }
        defer {
            clock.cancel()
            process.end()
        }
        for await line in process.lines { if let limits = try find(line, process) { return limits } }
        throw LimitProblem.unreadable
    }
}
