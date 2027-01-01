import Core
import Foundation

/// Something that a coding agent wants to do and may not do without being asked.
struct AgentRequest: Identifiable, Equatable, Sendable {
    let id: UUID
    let agent: CodingAgent
    /// "Run a command", "Change a file", or the name of the tool.
    let title: String
    /// The whole command, or what else the tool was given. Never shortened, because the user decides by it.
    let detail: String
    /// The reason the agent gives, if it does.
    let reason: String?
    let folder: String
    let arrived: Date

    /// nil if this is nothing to allow or deny here. The agent then asks in its own window.
    init?(agent: CodingAgent, event: Data, id: UUID = UUID(), now: Date = .now) {
        guard let all = try? JSONSerialization.jsonObject(with: event) as? [String: Any] else { return nil }
        let call = all["toolCall"] as? [String: Any]
        guard let tool = (agent == .antigravity ? call?["name"] : all["tool_name"]) as? String else { return nil }
        // These two are questions with more answers than yes and no.
        guard !["AskUserQuestion", "ExitPlanMode", "request_user_input"].contains(tool) else { return nil }
        let input = (agent == .antigravity ? call?["args"] : all["tool_input"]) as? [String: Any] ?? [:]
        let command = (input["command"] ?? input["CommandLine"]) as? String, file = (input["file_path"] ?? input["Path"]) as? String
        (self.id, self.agent, arrived) = (id, agent, now)
        title = switch tool {
        case "Bash", "run_command", "Monitor": "Run a command"
        case "Edit", "MultiEdit", "NotebookEdit", "apply_patch", "edit_file": "Change a file"
        case "Write", "write_file": "Write a file"
        case "WebFetch": "Open a web page"
        default: "Use \(Self.visible(tool))"
        }
        let shown: String
        if let command { shown = command } else {
            // Everything that was given, so nothing stays hidden. The file comes first.
            let rest = input.filter { file == nil || !["file_path", "Path"].contains($0.key) }
            let text = rest.isEmpty ? nil : (try? JSONSerialization.data(withJSONObject: rest, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])).flatMap { String(data: $0, encoding: .utf8) }
            shown = [file, text].compactMap(\.self).joined(separator: "\n")
        }
        detail = Self.visible(shown)
        reason = ((input["description"] ?? input["toolSummary"]) as? String).map(Self.visible).flatMap { $0.isEmpty ? nil : $0 }
        folder = Self.visible((all["cwd"] as? String).map { ($0 as NSString).lastPathComponent } ?? "")
    }

    /// Characters that cannot be seen, or that turn the direction of text around, could make a command look harmless.
    static func visible(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { scalar in
            if scalar == "\n" || scalar == "\t" { return scalar }
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate, .unassigned: return "\u{FFFD}"
            default: return scalar
            }
        }))
    }

    /// What the helper prints for the agent.
    static func reply(_ answer: AgentAnswer, to agent: CodingAgent) -> String {
        let no = "The user denied this in the notch."
        return switch (agent, answer) {
        case (.antigravity, .allow): #"{"decision":"auto_approve"}"#
        case (.antigravity, .deny): #"{"decision":"deny","reason":"\#(no)"}"#
        // Without a decision Antigravity goes on with its own rules.
        case (.antigravity, .askThere): "{}"
        case (_, .allow): #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}"#
        case (_, .deny): #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"\#(no)"}}}"#
        case (_, .askThere): ""
        }
    }
}
