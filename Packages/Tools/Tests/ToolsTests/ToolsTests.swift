import AppKit
import Core
import DesignSystem
import Foundation
import Testing
import Today
@testable import Tools

@Suite struct CopyRulesTests {
    @Test(arguments: [("#fff", Copy.Kind.colour), (" #0A66DB\n", .colour), ("#12", .text), ("#hello!", .text), ("https://example.com/a?b=c", .link), ("see https://example.com", .text), ("ftp://example.com", .text),
                      ("let a = 1;\nfunc b() { a }", .code), ("Milk (2), eggs; bread", .text), ("Call me back", .text)])
    func tellsKindsApart(text: String, kind: Copy.Kind) { #expect(CopyRules.kind(of: text) == kind) }

    @Test func readsColours() {
        #expect(CopyRules.colour("#0A66DB") == RGB(hex: 0x0A66DB) && CopyRules.colour("#0A66DB80") == RGB(hex: 0x0A66DB) && CopyRules.colour("#f80") == RGB(hex: 0xFF8800))
    }
}

@MainActor
@Suite struct CopyStoreTests {
    private func store(_ behaviour: NSPasteboard.AccessBehavior = .alwaysAllow) -> (CopyStore, NSPasteboard) {
        let board = NSPasteboard.withUniqueName()
        return (CopyStore(board: board, behaviour: { behaviour }), board)
    }

    private func put(_ text: String, on board: NSPasteboard, mark: String? = nil) {
        board.clearContents()
        board.setString(text, forType: .string)
        if let mark { board.setData(Data(), forType: .init(mark)) }
    }

    @Test func keepsTheNewestFirstAndOnlyOnce() async {
        let (store, board) = store(); defer { board.releaseGlobally() }
        for text in ["one", "two", "one"] {
            put(text, on: board)
            await store.look()
        }
        #expect(store.items.map(\.text) == ["one", "two"])
    }

    @Test(arguments: ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"]) func neverKeepsSecrets(mark: String) async {
        let (store, board) = store(); defer { board.releaseGlobally() }
        put("hunter2", on: board, mark: mark)
        await store.look()
        #expect(store.items.isEmpty)
    }

    /// Reading would make macOS ask each time.
    @Test func readsNothingWithoutPermission() async {
        for (behaviour, access) in [(NSPasteboard.AccessBehavior.ask, CopyStore.Access.asks), (.alwaysDeny, .refused)] {
            let (store, board) = store(behaviour); defer { board.releaseGlobally() }
            put("text", on: board)
            await store.look()
            #expect(store.items.isEmpty && store.access == access)
        }
    }

    @Test func putsOneBackWithoutTakingItAgain() async {
        let (store, board) = store(); defer { board.releaseGlobally() }
        for text in ["one", "two"] {
            put(text, on: board)
            await store.look()
        }
        store.use(store.items[1].id)
        await store.look()
        #expect(board.string(forType: .string) == "one" && store.items.map(\.text) == ["two", "one"])
    }

    @Test func hasALimitAndForgetsWhenSwitchedOff() {
        let (store, board) = store(); defer { board.releaseGlobally() }
        for number in 0..<40 { store.add(Copy(.text("text \(number)"), at: .now)) }
        #expect(store.items.count == CopyRules.limit && store.items.first?.text == "text 39")
        store.setOn(false)
        #expect(store.items.isEmpty && store.access == .off)
    }
}

@Suite struct SystemTests {
    @Test func ratesComeFromTwoReadings() {
        #expect(Counters.rate(1000, 5000, 2) == 2000)
        // A disk was removed, or the counter began again.
        #expect(Counters.rate(5000, 1000, 2) == 0 && Counters.rate(0, 10, 0) == 0)
        #expect(Counters(busy: 150, ticks: 400).load(since: Counters(busy: 100, ticks: 200)) == 0.25)
        #expect(Counters().load(since: Counters()) == 0)
    }

    @Test func numbersStayShort() {
        #expect([0, 999, 11_400, 999_600, 1_240_000, 352_000_000_000].map(SystemText.bytes) == ["0 KB", "1 KB", "11 KB", "1.0 MB", "1.2 MB", "352 GB"])
        #expect([0, 999, 1000, 20_000, 5e9].map(Stream.pace) == [0, 0, 1, 2, 5])
    }

    /// Against the real counters of this Mac.
    @Test func readsThisMac() async throws {
        let mac = MacSystem()
        #expect(await mac.reading().cpu > 0)
        try await Task.sleep(for: .milliseconds(1100))
        let now = await mac.reading()
        #expect((0...1).contains(now.cpu) && now.cpu > 0)
        #expect(now.memoryUsed > 500_000_000 && now.memoryUsed < now.memoryTotal)
        #expect(now.diskFree > 0 && now.diskFree < now.diskTotal)
    }
}

@Suite struct ScriptTests {
    private func script(_ text: String, speed: Int = 120) -> Script { Script(text, speed: speed, width: 100) { CGFloat($0.count * 10) } }

    @Test func breaksLinesThatFit() {
        let script = script("one two three four\nfive")
        #expect(script.lines.map { $0.words.joined(separator: " ") } == ["one two", "three four", "five"])
        #expect(script.lines.map(\.first) == [0, 2, 4])
        #expect((0..<5).map(script.line(ofWord:)) == [0, 0, 1, 1, 2])
    }

    @Test func takesAsLongAsTheSpeedSays() {
        let slow = script("one two three four five six", speed: 60), fast = script("one two three four five six", speed: 180)
        #expect(abs(slow.duration - 6) < 1e-9 && abs(fast.duration - 2) < 1e-9)
        #expect(zip(slow.starts, slow.starts.dropFirst()).allSatisfy { $0 < $1 })
        #expect(slow.word(at: 0) == 0 && slow.word(at: 5.99) == 5)
    }

    @Test func nothingAndOneLongWord() {
        #expect(script(" \n ").wordCount == 0 && script("").duration == 0)
        #expect(script("incomprehensibilities").lines.count == 1)
    }

    @MainActor @Test func runsToTheEndAndStartsAgain() async throws {
        let settings = AppSettings(defaults: try #require(UserDefaults(suiteName: "tools-test-\(UUID().uuidString)")))
        settings.script = "a b c"
        settings.scriptSpeed = 260
        let store = PrompterStore(settings: settings)
        store.perform(.play)
        for _ in 0..<200 where store.isPlaying { try await Task.sleep(for: .milliseconds(20)) }
        #expect(store.isAtEnd && !store.isPlaying && store.remaining == 0)
        store.perform(.play)
        #expect(store.word == 0 && store.isPlaying)
        store.pause()
    }
}

@Suite struct CallTests {
    private let running = [CallApp(bundleID: "com.google.Chrome", name: "Chrome"), CallApp(bundleID: "com.apple.Safari", name: "Safari"), CallApp(bundleID: "us.zoom.xos", name: "Zoom")]

    @Test(arguments: [("com.google.Chrome.helper", "Chrome"), ("com.apple.WebKit.GPU", "Safari"), ("us.zoom.xos", "Zoom"), ("com.google.ChromeOther", nil), ("com.apple.corespeechd", nil)])
    func findsTheAppBehindAHelper(bundle: String, name: String?) { #expect(CallApp.owner(of: bundle, among: running)?.name == name) }

    /// Only looks. The switch is not touched, because someone may be in a call.
    @Test func readsTheMicrophoneOfThisMac() async {
        let state = await MacCalls().state()
        #expect(state.microphone != nil || !state.canMute)
    }

    /// Switches the real microphone off and on again at once. Only on request, and not while an app listens:
    /// `MICROPHONE=1 swift test --filter switchesTheRealMicrophone`
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MICROPHONE"] != nil)) func switchesTheRealMicrophone() async throws {
        let mac = MacCalls(), before = await mac.state()
        try #require(before.app == nil && before.canMute && !before.isMuted)
        #expect(await mac.mute(true))
        #expect(await mac.state().isMuted)
        // As when the app quits.
        MacCalls.unmuteNow()
        #expect(await !mac.state().isMuted)
        #expect(await mac.mute(true))
        #expect(await mac.mute(false))
        #expect(await !mac.state().isMuted)
    }

    @Test func scriptsOnlyForKnownBrowsers() {
        #expect(CallTab.script(.close, in: "us.zoom.xos") == nil)
        if let folder = ProcessInfo.processInfo.environment["SCRIPTS"] {
            for (name, id) in [("safari", "com.apple.Safari"), ("chrome", "com.google.Chrome")] {
                for act in [CallTab.Act.show, .close] { try? CallTab.script(act, in: id)?.write(toFile: "\(folder)/\(name)-\(act).applescript", atomically: true, encoding: .utf8) }
            }
        }
        #expect(CallTab.script(.close, in: "com.google.Chrome")?.contains("close t") == true)
        #expect(CallTab.script(.show, in: "com.google.Chrome")?.contains("close") == false)
    }

    /// The condition runs in AppleScript itself, on plain texts and without any browser.
    @Test func tellsCallsFromOtherPages() throws {
        let pages = [("https://meet.google.com/abc-defg-hij", true), ("https://meet.google.com/abc-defg-hij?authuser=0", true), ("https://meet.google.com/", false), ("https://meet.google.com/landing?hs=197&authuser=0", false),
                     ("https://app.zoom.us/wc/123/join", true), ("https://app.zoom.us/", false), ("https://example.com/?u=https://meet.google.com/abc-defg-hij", false), ("", false)]
        for (page, isCall) in pages {
            var problem: NSDictionary?
            let answer = try #require(NSAppleScript(source: "set a to \"\(page)\"\nreturn \(CallTab.isCall)")).executeAndReturnError(&problem)
            #expect(problem == nil && answer.booleanValue == isCall, "\(page)")
        }
        #expect(CallTab.script(.close, in: "com.apple.Safari")?.contains("found > 1") == true && CallTab.script(.show, in: "com.apple.Safari")?.contains("found > 1") == false)
    }

    @Test func findsMeetingLinks() {
        #expect(MeetingLink.find(in: [nil, "Room 4", "Join: https://us02web.zoom.us/j/123?pwd=x or call"])?.host() == "us02web.zoom.us")
        #expect(MeetingLink.find(in: ["https://example.com/meet.google.com/a", "https://notzoom.us/j/1", "http://meet.google.com/abc"]) == nil)
    }

    @Test func choosesTheMeetingThatMatters() {
        let now = Date(timeIntervalSince1970: 1_800_000_000), link = URL(string: "https://meet.google.com/abc-defg-hij")
        func event(_ id: String, _ from: Double, _ to: Double, link: URL?) -> DayEvent {
            DayEvent(id: id, title: id, start: now.addingTimeInterval(from * 60), end: now.addingTimeInterval(to * 60), color: Palette.primary, link: link)
        }
        let running = event("running", -50, 10, link: link), soon = event("soon", 4, 30, link: link), later = event("later", 60, 90, link: link), plain = event("plain", 1, 9, link: nil)
        #expect(CallStore.next(of: [later, plain, soon, running], at: now) == soon)
        #expect(CallStore.next(of: [later, running], at: now) == running)
        #expect(CallStore.next(of: [plain, later], at: now) == later)
        #expect(CallStore.next(of: [plain], at: now) == nil)
    }
}

/// Answers with fixed pieces, or waits for ever after them.
private actor FakeChat: ChatEngine {
    var asked: [(question: String, earlier: Int)] = []
    private(set) var closed = 0
    private let pieces: [String], hangs: Bool, problem: ChatProblem?

    init(_ pieces: [String] = [], hangs: Bool = false, problem: ChatProblem? = nil) { (self.pieces, self.hangs, self.problem) = (pieces, hangs, problem) }

    func prepare() throws { if problem == .missing { throw ChatProblem.missing } }
    func close() { closed += 1 }
    func answer(_ question: String, earlier: [ChatMessage]) -> AsyncThrowingStream<String, any Error> {
        asked.append((question, earlier.count))
        return AsyncThrowingStream { feed in
            pieces.forEach { feed.yield($0) }
            if !hangs { feed.finish(throwing: problem) }
        }
    }
}

@MainActor
@Suite struct ChatTests {
    private func wait(_ done: () -> Bool) async { for _ in 0..<300 where !done() { try? await Task.sleep(for: .milliseconds(10)) } }

    @Test func aConversationGrows() async {
        let engine = FakeChat(["Hel", "lo"]), store = ChatStore(.claude, engine: engine)
        store.draft = "  hi  "
        store.send(copy: "not wanted")
        #expect(store.draft.isEmpty && store.isAnswering && !store.canSend)
        await wait { !store.isAnswering }
        #expect(store.messages.map(\.text) == ["hi", "Hello"] && store.messages.map(\.isMine) == [true, false] && store.hasNews)
        store.draft = "more"
        store.addsCopy = true
        store.send(copy: "copied")
        await wait { !store.isAnswering }
        let asked = await engine.asked
        #expect(asked.map(\.question) == ["hi", "more\n\ncopied"] && asked.map(\.earlier) == [0, 2])
        store.restart()
        #expect(store.messages.isEmpty)
    }

    @Test func stoppingKeepsWhatIsThere() async {
        let engine = FakeChat(["Half an "], hangs: true), store = ChatStore(.chatgpt, engine: engine)
        store.draft = "a question"
        store.send(copy: nil)
        try? await Task.sleep(for: .milliseconds(50))
        store.stop()
        #expect(!store.isAnswering && store.problem == nil)
        #expect(store.messages.first?.text == "a question")
        for _ in 0..<200 where await engine.closed == 0 { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(await engine.closed == 1)
        // A question right after stopping is not ended with the old one.
        store.draft = "next"
        store.send(copy: nil)
        store.stop()
        store.draft = "and next"
        store.send(copy: nil)
        await wait { store.messages.last?.text == "Half an " }
        #expect(store.isAnswering && store.messages.last?.text == "Half an ")
        #expect(await engine.closed == 2)
    }

    @Test(arguments: [ChatProblem.signedOut, .said("You have hit your limit")]) func saysWhatIsWrong(problem: ChatProblem) async {
        let store = ChatStore(.chatgpt, engine: FakeChat(problem: problem))
        store.draft = "x"
        store.send(copy: nil)
        await wait { !store.isAnswering }
        // The question is back in the field for another try.
        #expect(store.problem == problem && store.messages.isEmpty && store.draft == "x" && store.canSend)
    }

    @Test func missingProgramShowsBeforeTheFirstQuestion() async {
        let store = ChatStore(.chatgpt, engine: FakeChat(problem: .missing))
        store.setInView(true)
        await wait { store.problem != nil }
        #expect(store.problem == .missing && store.messages.isEmpty)
    }

    /// Nobody is ever asked to pay, and everyone can talk to Claude.
    @Test(arguments: [ChatProblem.missing, .signedOut, .free, .costs]) func withoutAPaidPlanTheQuestionGoesToTheClaudeApp(problem: ChatProblem) async throws {
        let opened = Box<[URL]>([]), engine = FakeChat(problem: problem)
        let store = ChatStore(.claude, engine: engine, app: ClaudeApp(isHere: { true }, open: { opened.value.append($0); return true }))
        store.setInView(true)
        store.draft = "x"
        if problem != .missing { store.send(copy: nil) }
        await wait { store.problem == problem && !store.isAnswering }
        #expect(store.goesToApp && opened.value.isEmpty && store.draft == "x")
        store.draft = "1 + 1 & \"more\"?\nSecond line"
        store.send(copy: nil)
        let link = try #require(opened.value.first)
        #expect(link.scheme == "claude" && link.host() == "claude.ai" && link.path() == "/new" && link.absoluteString.contains("1%20%2B%201%20%26"))
        #expect(URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems == [URLQueryItem(name: "q", value: "1 + 1 & \"more\"?\nSecond line")])
        #expect(store.draft.isEmpty && store.messages.isEmpty && store.note != nil && opened.value.count == 1)
        store.draft = String(repeating: "a", count: ClaudeApp.longest + 1)
        store.send(copy: nil)
        #expect(opened.value.count == 1 && !store.draft.isEmpty)
    }

    @Test func withoutTheClaudeAppNothingIsSent() async {
        let store = ChatStore(.claude, engine: FakeChat(problem: .missing), app: ClaudeApp(isHere: { false }, open: { _ in false }))
        store.setInView(true)
        await wait { store.problem != nil }
        store.draft = "x"
        #expect(store.goesToApp && !store.hasApp && !store.canSend)
        // ChatGPT answers here in every plan.
        let other = ChatStore(.chatgpt, engine: FakeChat(problem: .missing))
        other.setInView(true)
        await wait { other.problem != nil }
        #expect(!other.goesToApp)
    }

    /// The forms of `claude auth status`. The ones with a free plan are an assumption: there is no such account here.
    @Test(arguments: [
        (#"{"loggedIn": true, "authMethod": "claude.ai", "apiProvider": "firstParty", "subscriptionType": "pro"}"#, nil),
        (#"{"loggedIn": true, "authMethod": "claude.ai", "apiProvider": "firstParty", "subscriptionType": "free"}"#, ChatProblem.free),
        (#"{"loggedIn": true, "authMethod": "claude.ai", "apiProvider": "firstParty"}"#, .free),
        (#"{"loggedIn": false, "authMethod": "none", "apiProvider": "firstParty", "loginExpiresAt": null}"#, .signedOut),
        (#"{"loggedIn": true, "authMethod": "api_key", "apiProvider": "firstParty", "apiKeySource": "ANTHROPIC_API_KEY"}"#, .costs),
        (#"{"loggedIn": true, "authMethod": "third_party", "apiProvider": "bedrock"}"#, .costs),
    ] as [(String, ChatProblem?)]) func onlyAPlanIsUsedAndNeverAKey(status: String, problem: ChatProblem?) {
        #expect(ClaudeEngine.problem(signIn: Data(status.utf8)) == problem)
    }

    @Test func chatGPTIsUsedWithAnAccountAndNeverWithAKey() {
        #expect(ChatGPTEngine.problem(account: "chatgpt", needsSignIn: true) == nil)
        #expect(ChatGPTEngine.problem(account: nil, needsSignIn: true) == .signedOut)
        for other in ["apiKey", "amazonBedrock", "gcp"] { #expect(ChatGPTEngine.problem(account: other, needsSignIn: true) == .costs) }
        #expect(ChatGPTEngine.problem(account: nil, needsSignIn: false) == .costs)
        guard case .said = ClaudeEngine.problem(signIn: Data("unknown command".utf8)) else { return #expect(Bool(false)) }
    }

    @Test func theProgramEndsSomeTimeAfterLeaving() async {
        let engine = FakeChat(["a"]), store = ChatStore(.claude, engine: engine, patience: .milliseconds(60))
        store.setInView(true)
        store.setInView(false)
        store.setInView(true)
        try? await Task.sleep(for: .milliseconds(120))
        #expect(await engine.closed == 0)
        store.setInView(false)
        // Not a fixed time, which is too short while the Mac is busy.
        let end = ContinuousClock.now + .seconds(3)
        while await engine.closed == 0, ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(await engine.closed == 1)
    }

    @Test func aNewProgramHearsTheConversation() {
        let earlier = [ChatMessage(isMine: true, text: "My cat is Mo"), ChatMessage(isMine: false, text: "Nice")]
        let text = ChatRules.question("Its name?", after: earlier)
        #expect(text.contains("User: My cat is Mo") && text.contains("You: Nice") && text.hasSuffix("Its name?"))
        #expect(ChatRules.question("x", after: []) == "x")
        #expect(ChatRules.question("x", after: [ChatMessage(isMine: true, text: String(repeating: "a", count: 90_000))]).count < 25_000)
    }

    /// An unknown switch would keep the program from starting.
    @Test func switchesOffOnlyWhatIsThere() {
        let arguments = ChatGPTEngine.arguments(features: "shell_tool   stable  true\nsomething_new  stable  true\nhooks stable true", settings: "model = \"x\"\n[mcp_servers.node_repl]\n[mcp_servers.node_repl.env]\n[mcp_servers.\"my server\"]\n[plugins.\"a\"]")
        #expect(arguments == ["-c", "features.hooks=false", "-c", "features.shell_tool=false", "-c", "mcp_servers.\"my server\".enabled=false", "-c", "mcp_servers.node_repl.enabled=false", "app-server"])
    }

    @Test func claudeGetsNoToolButSearching() {
        let arguments = ClaudeEngine.arguments
        #expect(arguments[arguments.firstIndex(of: "--tools")! + 1] == "WebSearch" && arguments.contains("--restricted") && arguments.contains("--no-session-persistence"))
        #expect(ClaudeEngine.problem("Not logged in · Please run /login") == .signedOut)
        #expect(Set(LineProcess.environment.keys).isSubset(of: ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "PATH"]))
    }

    @Test func readsTheParts() {
        let blocks = AnswerBlock.read("One\ntwo\n\n- a\n  - b\n2. c\n# Title\n```swift\nlet x = 1\n\n- no item\n```\nend")
        #expect(blocks == [.text("One\ntwo"), .item(mark: "•", text: "a", depth: 0), .item(mark: "•", text: "b", depth: 1), .item(mark: "2.", text: "c", depth: 0), .text("**Title**"), .code("let x = 1\n\n- no item"), .text("end")])
        #expect(AnswerBlock.read("```\nhalf") == [.code("half")] && AnswerBlock.read("") == [])
    }

    @Test func opensOnlyWebAddresses() {
        let text = AnswerBlock.styled("[a](https://example.com) [b](file:///etc/hosts) [c](claude://x) **d**")
        #expect(text.runs.compactMap(\.link).map(\.absoluteString) == ["https://example.com"] && String(text.characters) == "a b c d")
    }

    /// Asks the real programs, which uses the user's plans: `CHAT=1 swift test --filter answersForReal`
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CHAT"] != nil), arguments: Assistant.allCases) func answersForReal(assistant: Assistant) async {
        let store = ChatStore(assistant)
        store.setInView(true)
        store.draft = "My cat is called Mo. Answer with the one word OK."
        store.send(copy: nil)
        for _ in 0..<3000 where store.isAnswering { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(store.problem == nil && store.messages.last?.text.contains("OK") == true)
        // Ends the program in the middle. The next one has to know the conversation.
        store.draft = "Count slowly from 1 to 300 in words."
        store.send(copy: nil)
        for _ in 0..<1500 where (store.messages.last?.text.count ?? 0) < 20 { try? await Task.sleep(for: .milliseconds(10)) }
        store.stop()
        let half = store.messages.last?.text ?? ""
        store.draft = "What is my cat called? One word."
        store.send(copy: nil)
        for _ in 0..<3000 where store.isAnswering { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(!half.isEmpty && store.problem == nil && store.messages.last?.text.contains("Mo") == true, "\(store.messages.map(\.text)) \(String(describing: store.problem))")
    }
}

/// Something that a closure fills.
@MainActor final class Box<Value> {
    var value: Value
    init(_ value: Value) { self.value = value }
}
