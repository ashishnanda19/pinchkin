import AppKit
import Core
import Observation

/// Words as they were understood. Until a phrase is final, each new version replaces the one before.
struct Heard: Equatable, Sendable {
    let text: String, isFinal: Bool
}

enum SpeechEvent: Equatable, Sendable {
    /// macOS fetches what it needs to understand this language. Only the first time.
    case loading
    case listening
    /// How loud it is, from 0 to 1.
    case level(Float)
    case heard(Heard)
}

enum SpeechProblem: Error, Equatable {
    case notAllowed, noMicrophone, noLanguage
    /// Not one sound has come, for example because the microphone is muted.
    case silent
}

protocol SpeechSource: Sendable {
    /// Ends when the last words have been understood after `finish`, or at once when nobody reads it any more.
    func listen() async -> AsyncThrowingStream<SpeechEvent, any Error>
    /// Closes the microphone.
    func finish() async
}

/// Puts what is heard into a text that the user may go on changing.
struct SpokenText {
    private var before: String, after = "", phrase = "", last: String
    /// The phrase that is still growing was changed by hand. The rest of it is left out, or it would come twice.
    private var skips = false

    init(after text: String) { (before, last) = (text, text) }

    /// The new text, or nil if nothing changes.
    mutating func hear(_ heard: Heard, in text: String) -> String? {
        if text != last {
            if !phrase.isEmpty, let place = text.range(of: phrase, options: .backwards) {
                (before, after) = (String(text[..<place.lowerBound]), String(text[place.upperBound...]))
            } else { (before, after, skips) = (text, "", !phrase.isEmpty) }
            last = text
        }
        let words = heard.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if skips {
            if heard.isFinal { (skips, phrase) = (false, "") }
            return nil
        }
        phrase = words.isEmpty || before.isEmpty || before.last?.isWhitespace == true ? words : " " + words
        last = before + phrase + after
        if heard.isFinal { (before, phrase) = (before + phrase, "") }
        return last
    }
}

/// Writes down what the user says, on this Mac. The microphone is open only between a click and the next one, and never
/// for something that is not in view.
@MainActor
@Observable
public final class Dictation {
    /// What it writes into.
    public private(set) var target: Tool?
    public private(set) var isListening = false
    private(set) var isLoading = false
    private(set) var problem: SpeechProblem?

    /// The microphone closes when nothing was said for this long.
    private let patience: Duration
    @ObservationIgnored private let source: any SpeechSource
    @ObservationIgnored private let open: @MainActor () -> Void
    @ObservationIgnored private var hearing: Task<Void, Never>?
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private var isLoud = false
    /// Goes straight to the layers of the button. Nothing else has to be drawn again ten times a second.
    @ObservationIgnored var onLevel: ((Float) -> Void)?

    public convenience init() {
        self.init(source: MacSpeech()) { AppLink.open(page: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") }
    }

    init(source: any SpeechSource, patience: Duration = .seconds(30), openSettings: @escaping @MainActor () -> Void) { (self.source, self.patience, open) = (source, patience, openSettings) }

    func openSettings() { open() }

    func start(_ tool: Tool, read: @escaping @MainActor () -> String, write: @escaping @MainActor (String) -> Void) {
        let old = hearing
        cancel()
        (target, isLoud) = (tool, false)
        hearing = Task { [weak self, source] in
            // Two at once would fight for the microphone.
            await old?.value
            var text = SpokenText(after: read()), failure: SpeechProblem?
            do {
                for try await event in await source.listen() {
                    guard let self, !Task.isCancelled else { break }
                    switch event {
                    case .loading: isLoading = true
                    case .listening:
                        (isLoading, isListening) = (false, true)
                        wait()
                    case .level(let level):
                        if level > 0 { isLoud = true }
                        onLevel?(level)
                    case .heard(let heard):
                        if let new = text.hear(heard, in: read()) { write(new) }
                        if isListening { wait() }
                    }
                }
            } catch {
                failure = error as? SpeechProblem ?? .noMicrophone
                Log.tools.error("dictation ended: \(String(describing: type(of: error)), privacy: .public)")
            }
            await source.finish()
            if !Task.isCancelled { self?.end(failure) }
        }
    }

    private func wait() {
        waiting?.cancel()
        waiting = Task { [weak self, patience] in
            do {
                try await Task.sleep(for: patience / 8)
                // A muted microphone gives perfect silence. In a room there is always some noise.
                if let self, !isLoud { return end(.silent) }
                try await Task.sleep(for: patience * 7 / 8)
            } catch { return }
            self?.finish()
        }
    }

    /// Closes the microphone. The last words still come.
    func finish() {
        guard target != nil else { return }
        guard isListening else { return cancel() }
        waiting?.cancel()
        isListening = false
        Task { [source] in await source.finish() }
        waiting = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            self?.cancel()
        }
    }

    /// At once. What is already written stays.
    func cancel() {
        guard target != nil || problem != nil else { return }
        end(nil)
    }

    private func end(_ problem: SpeechProblem?) {
        hearing?.cancel()
        waiting?.cancel()
        waiting = nil
        (target, isListening, isLoading, self.problem) = (nil, false, false, problem)
    }
}
