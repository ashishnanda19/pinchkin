import AppKit
import Core
import Observation

/// Goes through a text at the speed of someone speaking.
@MainActor
@Observable
public final class PrompterStore {
    nonisolated static let fontSize: CGFloat = 24
    nonisolated static let width: CGFloat = 396

    private(set) var script = Script("", speed: 1, width: 1, measure: { _ in 0 })
    /// The word that is being spoken. At the end it is one past the last.
    private(set) var word = 0
    public private(set) var isPlaying = false
    var line: Int { script.line(ofWord: min(word, max(script.wordCount - 1, 0))) }
    var isAtEnd: Bool { script.wordCount > 0 && word >= script.wordCount }
    var remaining: Double { script.duration - script.starts[min(word, script.wordCount)] }
    var progress: Double { script.duration > 0 ? script.starts[min(word, script.wordCount)] / script.duration : 0 }

    /// The text while it is being changed.
    var draft = ""

    let settings: AppSettings
    @ObservationIgnored private var running: Task<Void, Never>?

    public init(settings: AppSettings) {
        self.settings = settings
        layOut()
    }

    /// After the text or the speed has changed.
    func layOut() {
        let font = NSFont.systemFont(ofSize: Self.fontSize, weight: .semibold)
        script = Script(settings.script, speed: settings.scriptSpeed, width: Self.width) { ($0 as NSString).size(withAttributes: [.font: font]).width }
        word = min(word, script.wordCount)
    }

    func write(_ text: String) {
        pause()
        settings.script = text
        word = 0
        layOut()
    }

    public func perform(_ command: PrompterCommand) {
        switch command {
        case .play: play()
        case .pause: pause()
        case .restart: move(to: 0)
        case .line(let line): if script.lines.indices.contains(line) { move(to: script.lines[line].first) }
        case .speed(let speed):
            settings.scriptSpeed = min(max(speed, AppSettings.scriptSpeedRange.lowerBound), AppSettings.scriptSpeedRange.upperBound)
            layOut()
            if isPlaying { play() }
        }
    }

    private func move(to word: Int) {
        self.word = word
        if isPlaying { play() }
    }

    private func play() {
        guard script.wordCount > 0 else { return }
        if isAtEnd { word = 0 }
        running?.cancel()
        isPlaying = true
        // Measured from one start, so the waits cannot add up to a delay.
        let begin = ContinuousClock.now, from = script.starts[word]
        running = Task { [weak self] in
            while let self, isPlaying, word < script.wordCount {
                do { try await Task.sleep(until: begin + .seconds(script.starts[word + 1] - from), clock: .continuous) } catch { return }
                word = script.word(at: script.starts[word + 1] + 1e-6)
                if word + 1 == script.starts.count { word = script.wordCount }
            }
            self?.isPlaying = false
        }
    }

    public func pause() {
        running?.cancel()
        running = nil
        if isPlaying { isPlaying = false }
    }
}
