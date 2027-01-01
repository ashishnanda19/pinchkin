import AVFoundation
import Core
import Foundation
import Testing
@testable import Tools

/// Says what it is told to, and stays open until it is finished.
private actor FakeSpeech: SpeechSource {
    private var feed: AsyncThrowingStream<SpeechEvent, any Error>.Continuation?
    private let problem: SpeechProblem?
    private(set) var finished = 0
    private let last: Heard?
    /// Sound that is there before anything else, so that no test has to be quick enough to send it.
    private let sound: Float?

    init(problem: SpeechProblem? = nil, last: Heard? = nil, sound: Float? = nil) { (self.problem, self.last, self.sound) = (problem, last, sound) }

    func listen() -> AsyncThrowingStream<SpeechEvent, any Error> {
        let (events, feed) = AsyncThrowingStream.makeStream(of: SpeechEvent.self)
        if let problem { feed.finish(throwing: problem) } else {
            self.feed = feed
            if let sound { feed.yield(.level(sound)) }
            feed.yield(.listening)
        }
        return events
    }
    func say(_ event: SpeechEvent) { feed?.yield(event) }
    func finish() {
        finished += 1
        if let last { feed?.yield(.heard(last)) }
        feed?.finish()
        feed = nil
    }
}

@Suite struct SpokenTextTests {
    private func heard(_ text: String, _ isFinal: Bool = false) -> Heard { Heard(text: text, isFinal: isFinal) }

    @Test func phrasesGrowAndStay() {
        var spoken = SpokenText(after: ""), text = ""
        for (words, isFinal) in [("Hello", false), ("Hello there", false), ("Hello there.", true), (" How", false), (" How are you?", true)] { text = spoken.hear(heard(words, isFinal), in: text) ?? text }
        #expect(text == "Hello there. How are you?")
    }

    @Test func startsAfterWhatIsWritten() {
        var spoken = SpokenText(after: "Explain this simply: ")
        let text1 = spoken.hear(heard("black holes"), in: "Explain this simply: ")
        #expect(text1 == "Explain this simply: black holes")
        var other = SpokenText(after: "Dear Ana,")
        let text2 = other.hear(heard("thanks"), in: "Dear Ana,")
        #expect(text2 == "Dear Ana, thanks")
    }

    @Test func typingInBetweenIsKept() {
        var spoken = SpokenText(after: "")
        var text = spoken.hear(heard("the blue"), in: "") ?? "nothing"
        // Something is typed after the words, which go on growing where they are.
        text += " (really)"
        text = spoken.hear(heard("the blue car"), in: text) ?? "nothing"
        #expect(text == "the blue car (really)")
        text = spoken.hear(heard("the blue car.", true), in: text) ?? "nothing"
        #expect(text == "the blue car. (really)")
    }

    @Test func aChangedPhraseDoesNotComeTwice() {
        var spoken = SpokenText(after: "")
        _ = spoken.hear(heard("recognise speech"), in: "")
        let mine = "wreck a nice beach"
        let text3 = spoken.hear(heard("recognise speech today"), in: mine)
        #expect(text3 == nil)
        let text4 = spoken.hear(heard("recognise speech today.", true), in: mine)
        #expect(text4 == nil)
        let text5 = spoken.hear(heard("Next"), in: mine)
        #expect(text5 == "wreck a nice beach Next")
    }
}

@MainActor
@Suite struct DictationTests {
    private func wait(_ done: () -> Bool) async { for _ in 0..<300 where !done() { try? await Task.sleep(for: .milliseconds(10)) } }

    private func start(_ voice: Dictation, _ text: Box<String>, _ tool: Tool = .claude) { voice.start(tool, read: { text.value }, write: { text.value = $0 }) }

    @Test func writesUntilItIsEnded() async {
        let source = FakeSpeech(last: Heard(text: "Hello.", isFinal: true)), voice = Dictation(source: source, openSettings: {}), text = Box("")
        start(voice, text)
        await wait { voice.isListening }
        await source.say(.heard(Heard(text: "Hello", isFinal: false)))
        await wait { text.value == "Hello" }
        #expect(voice.target == .claude)
        voice.finish()
        #expect(!voice.isListening)
        // The last words are still understood.
        await wait { voice.target == nil }
        #expect(text.value == "Hello." && voice.problem == nil)
        #expect(await source.finished > 0)
    }

    @Test func endingAtOnceWritesNothingMore() async {
        let source = FakeSpeech(last: Heard(text: "Too late", isFinal: true)), voice = Dictation(source: source, openSettings: {}), text = Box("")
        start(voice, text)
        await wait { voice.isListening }
        voice.cancel()
        for _ in 0..<200 where await source.finished == 0 { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(await source.finished > 0)
        #expect(text.value.isEmpty && voice.target == nil)
    }

    @Test func saysWhatIsWrong() async {
        let voice = Dictation(source: FakeSpeech(problem: .notAllowed), openSettings: {}), text = Box("")
        start(voice, text)
        await wait { voice.problem != nil }
        #expect(voice.problem == .notAllowed && voice.target == nil && !voice.isListening)
    }

    @Test func theMicrophoneClosesWhenNobodySpeaks() async {
        let voice = Dictation(source: FakeSpeech(sound: 0.2), patience: .milliseconds(400), openSettings: {}), text = Box("")
        start(voice, text)
        await wait { voice.target == nil }
        #expect(voice.target == nil && voice.problem == nil)
        // A muted one gives no sound at all, and that is said earlier.
        let muted = Dictation(source: FakeSpeech(), patience: .milliseconds(400), openSettings: {})
        start(muted, text)
        await wait { muted.problem != nil }
        #expect(muted.problem == .silent)
    }

    /// The real recognition of macOS with a spoken file, played without being heard. Opens no microphone.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LIVE_SPEECH"] != nil), .timeLimit(.minutes(1))) func realRecognition() async throws {
        let file = URL.temporaryDirectory.appending(path: "speech-\(UUID().uuidString).aiff")
        defer { try? FileManager.default.removeItem(at: file) }
        let say = Process()
        (say.executableURL, say.arguments) = (URL(filePath: "/usr/bin/say"), ["-o", file.path(percentEncoded: false), "What is the tallest mountain in Europe? Please answer in one sentence."])
        try say.run()
        say.waitUntilExit()
        let voice = Dictation(source: MacSpeech(.file(file)), openSettings: {}), text = Box("")
        var loudest: Float = 0
        voice.onLevel = { loudest = max(loudest, $0) }
        start(voice, text)
        for _ in 0..<1500 where !text.value.localizedCaseInsensitiveContains("one sentence") && voice.problem == nil { try await Task.sleep(for: .milliseconds(20)) }
        voice.finish()
        for _ in 0..<300 where voice.target != nil { try await Task.sleep(for: .milliseconds(10)) }
        print("HEARD", text.value, "loudest", loudest)
        #expect(voice.problem == nil && loudest > 0.3)
        #expect(text.value.localizedCaseInsensitiveContains("tallest mountain in Europe") && text.value.localizedCaseInsensitiveContains("one sentence"))
    }
}
