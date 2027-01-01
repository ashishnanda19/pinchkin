import AppKit
import Core
import Observation

/// A conversation with one assistant. It stays in memory and is gone when the app quits.
@MainActor
@Observable
public final class ChatStore {
    public let assistant: Assistant
    private(set) var messages: [ChatMessage] = []
    public var draft = ""
    /// Adds the newest copied text below the question.
    var addsCopy = false
    private(set) var isAnswering = false
    private(set) var problem: ChatProblem?
    /// An answer has come that nobody has seen yet.
    private(set) var hasNews = false
    /// What became of a question that was given to the Claude app.
    private(set) var note: String?
    /// The Claude app is on this Mac.
    private(set) var hasApp = false
    /// Claude cannot answer here without a paid plan. The app of Claude can, in every plan, so the question opens there.
    var goesToApp: Bool { assistant == .claude && [.missing, .signedOut, .free, .costs].contains(problem) }

    @ObservationIgnored private let engine: any ChatEngine
    @ObservationIgnored private let app: ClaudeApp
    /// How long the program waits for the next question after the chat was left. It takes 170 MB for Claude.
    @ObservationIgnored private let patience: Duration
    @ObservationIgnored private var asking: Task<Void, Never>?
    @ObservationIgnored private var closing: Task<Void, Never>?
    /// Ends the program after a stop. The next question waits for it, or it would be ended too.
    @ObservationIgnored private var renewing: Task<Void, Never>?
    @ObservationIgnored private var isInView = false

    public convenience init(_ assistant: Assistant) {
        self.init(assistant, engine: assistant == .claude ? ClaudeEngine() : ChatGPTEngine())
    }

    init(_ assistant: Assistant, engine: any ChatEngine, app: ClaudeApp = .onThisMac, patience: Duration = .seconds(300)) { (self.assistant, self.engine, self.app, self.patience) = (assistant, engine, app, patience) }

    var canSend: Bool { !isAnswering && !draft.allSatisfy(\.isWhitespace) && (!goesToApp || hasApp) }

    func setInView(_ inView: Bool) {
        guard inView != isInView else { return }
        isInView = inView
        if inView {
            (hasNews, note, hasApp) = (false, nil, app.isHere())
            closing?.cancel()
            guard !isAnswering else { return }
            // The program starts while the user is still typing.
            Task {
                do {
                    try await engine.prepare()
                    if !isAnswering { problem = nil }
                } catch { if !isAnswering { show(error) } }
            }
        } else { rest() }
    }

    private func rest() {
        closing?.cancel()
        guard !isInView, !isAnswering else { return }
        closing = Task { [patience, engine] in
            do { try await Task.sleep(for: patience) } catch { return }
            await engine.close()
        }
    }

    func send(copy: String?) {
        guard canSend else { return }
        let question = ChatRules.question(draft, copy: addsCopy ? copy : nil), earlier = messages
        note = nil
        if goesToApp { return hand(question) }
        (draft, addsCopy, problem, isAnswering) = ("", false, nil, true)
        closing?.cancel()
        let answer = ChatMessage(isMine: false, text: "")
        messages += [ChatMessage(isMine: true, text: question), answer]
        asking = Task {
            var text = "", shown = ContinuousClock.now - .seconds(1)
            await renewing?.value
            guard !Task.isCancelled else { return }
            do {
                for try await piece in try await engine.answer(question, earlier: earlier) {
                    text += piece
                    // Ten times a second reads as flowing, and every change lays out the whole text again.
                    guard shown.duration(to: .now) > .milliseconds(100) else { continue }
                    shown = .now
                    put(text, in: answer.id)
                }
            } catch { if !Task.isCancelled { show(error) } }
            // Stopped: `stop` has tidied up.
            guard !Task.isCancelled else { return }
            put(text, in: answer.id)
            finish()
            // Nothing came back: the question goes into the field again, ready for another try.
            if problem != nil, text.isEmpty, messages.last?.isMine == true {
                messages.removeLast()
                if draft.isEmpty { draft = question }
            }
            if !isInView, !text.isEmpty { hasNews = true }
        }
    }

    /// The question waits in the field of a new chat there. Claude sends nothing by itself, and the answer stays in its window.
    private func hand(_ question: String) {
        guard let link = ClaudeApp.link(question) else {
            note = "This is too long to hand over. Shorten it to about \(ClaudeApp.longest.formatted()) characters."
            return
        }
        guard app.open(link) else {
            note = "The Claude app did not open."
            return
        }
        (draft, addsCopy, note) = ("", false, "Your question waits in the Claude app. Press Return there to send it.")
    }

    private func put(_ text: String, in id: UUID) {
        guard let index = messages.firstIndex(where: { $0.id == id }), messages[index].text != text else { return }
        messages[index].text = text
    }

    private func finish() {
        if messages.last?.text.isEmpty == true { messages.removeLast() }
        isAnswering = false
        rest()
    }

    private func show(_ error: any Error) {
        guard !(error is CancellationError) else { return }
        problem = error as? ChatProblem ?? .said(error.localizedDescription)
        Log.tools.error("\(self.assistant.rawValue, privacy: .public) did not answer")
    }

    /// Ends the answer and keeps what is there. The program is started again and told the conversation with the next question.
    func stop() {
        guard isAnswering else { return }
        asking?.cancel()
        finish()
        renew()
    }

    private func renew() {
        renewing = Task {
            await engine.close()
            if isInView { try? await engine.prepare() }
        }
    }

    func restart() {
        asking?.cancel()
        (messages, problem, isAnswering, hasNews) = ([], nil, false, false)
        renew()
    }

    /// Where to get or open what is missing.
    func help() {
        let workspace = NSWorkspace.shared
        switch assistant {
        case .claude:
            if goesToApp, !hasApp { if let page = URL(string: "https://claude.com/download") { workspace.open(page) } }
            else if problem == .signedOut, let terminal = workspace.urlForApplication(withBundleIdentifier: "com.apple.Terminal") { workspace.openApplication(at: terminal, configuration: .init()) }
            else if let page = URL(string: "https://code.claude.com/docs/en/setup") { workspace.open(page) }
        case .chatgpt:
            if let app = ChatGPTEngine.bundleIDs.lazy.compactMap(workspace.urlForApplication(withBundleIdentifier:)).first { workspace.openApplication(at: app, configuration: .init()) }
            else if let page = URL(string: "https://chatgpt.com/download") { workspace.open(page) }
        }
    }
}
