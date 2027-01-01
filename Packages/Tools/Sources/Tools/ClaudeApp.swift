import AppKit

/// The Claude app, reached through the link that Anthropic has made for other programs. It works in every plan, the free
/// one too. The link fills the field of a new chat and sends nothing.
struct ClaudeApp: Sendable {
    static let bundleID = "com.anthropic.claudefordesktop"
    /// Anthropic says that about 14,000 characters get through.
    static let longest = 13_000

    let isHere: @MainActor @Sendable () -> Bool
    let open: @MainActor @Sendable (URL) -> Bool

    static let onThisMac = ClaudeApp(isHere: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil }, open: { NSWorkspace.shared.open($0) })

    static func link(_ question: String) -> URL? {
        guard question.count <= longest, var link = URLComponents(string: "claude://claude.ai/new") else { return nil }
        link.queryItems = [URLQueryItem(name: "q", value: question)]
        // A plus sign would arrive as a space.
        link.percentEncodedQuery = link.percentEncodedQuery?.replacing("+", with: "%2B")
        return link.url
    }
}
