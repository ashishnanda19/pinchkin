import AVFoundation
import Core
import Speech
import Synchronization

/// The microphone and the speech recognition of macOS, which runs on this Mac. The sound is not kept and goes nowhere.
actor MacSpeech: SpeechSource {
    /// Where the sound comes from.
    enum Input: Sendable {
        case microphone
        /// For the tests. Plays a file without making it heard.
        case file(URL)
    }

    private struct Running {
        let engine: AVAudioEngine, sound: AsyncStream<AnalyzerInput>.Continuation, change: any NSObjectProtocol
    }

    private let input: Input
    private var running: Running?

    init(_ input: Input = .microphone) { self.input = input }

    func listen() -> AsyncThrowingStream<SpeechEvent, any Error> {
        let (events, feed) = AsyncThrowingStream.makeStream(of: SpeechEvent.self)
        let task = Task {
            do {
                try await hear(feed)
                feed.finish()
            } catch { feed.finish(throwing: error) }
        }
        feed.onTermination = { _ in task.cancel() }
        return events
    }

    func finish() {
        guard let running else { return }
        NotificationCenter.default.removeObserver(running.change)
        running.engine.stop()
        running.sound.finish()
        self.running = nil
    }

    private func hear(_ feed: AsyncThrowingStream<SpeechEvent, any Error>.Continuation) async throws {
        if case .microphone = input, await !AVCaptureDevice.requestAccess(for: .audio) { throw SpeechProblem.notAllowed }
        let (module, results) = try await Self.understanding { feed.yield(.loading) }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else { throw SpeechProblem.noLanguage }
        let analyzer = SpeechAnalyzer(modules: [module])
        try await analyzer.prepareToAnalyze(in: format)
        try Task.checkCancellation()
        let sound = try open(in: format, feed: feed)
        try await withTaskCancellationHandler {
            try await analyzer.start(inputSequence: sound)
            feed.yield(.listening)
            // Comes to its end after `finish`, when the last words are understood.
            async let end: Void = { _ = try? await analyzer.finalizeAndFinishThroughEndOfInput() }()
            for try await heard in results { feed.yield(.heard(heard)) }
            await end
        } onCancel: {
            Task {
                await self.finish()
                await analyzer.cancelAndFinishNow()
            }
        }
    }

    /// The newer recognition where this Mac has it, otherwise the one that macOS uses for dictation.
    private static func understanding(onLoad: () -> Void) async throws -> (any SpeechModule, AsyncThrowingStream<Heard, any Error>) {
        let locale = Locale.current, module: any SpeechModule, results: AsyncThrowingStream<Heard, any Error>, used: Locale
        if SpeechTranscriber.isAvailable, let found = await SpeechTranscriber.supportedLocale(equivalentTo: locale) {
            let speech = SpeechTranscriber(locale: found, preset: .progressiveTranscription)
            (module, results, used) = (speech, stream(speech.results) { Heard(text: String($0.text.characters), isFinal: $0.isFinal) }, found)
        } else if let found = await DictationTranscriber.supportedLocale(equivalentTo: locale) {
            let speech = DictationTranscriber(locale: found, preset: .progressiveLongDictation)
            (module, results, used) = (speech, stream(speech.results) { Heard(text: String($0.text.characters), isFinal: $0.isFinal) }, found)
        } else { throw SpeechProblem.noLanguage }
        if await AssetInventory.status(forModules: [module]) != .installed {
            onLoad()
            // An app may hold only a few languages. Ours needs one.
            for old in await AssetInventory.reservedLocales where old.identifier != used.identifier { _ = await AssetInventory.release(reservedLocale: old) }
            try await AssetInventory.assetInstallationRequest(supporting: [module])?.downloadAndInstall()
            guard await AssetInventory.status(forModules: [module]) == .installed else { throw SpeechProblem.noLanguage }
        }
        return (module, results)
    }

    private static func stream<Results: AsyncSequence & Sendable>(_ results: Results, _ read: @escaping @Sendable (Results.Element) -> Heard) -> AsyncThrowingStream<Heard, any Error> {
        AsyncThrowingStream { feed in
            let task = Task {
                do {
                    for try await result in results { feed.yield(read(result)) }
                    feed.finish()
                } catch { feed.finish(throwing: error) }
            }
            feed.onTermination = { _ in task.cancel() }
        }
    }

    private func open(in format: AVAudioFormat, feed: AsyncThrowingStream<SpeechEvent, any Error>.Continuation) throws -> AsyncStream<AnalyzerInput> {
        let engine = AVAudioEngine(), node: AVAudioNode, player: AVAudioPlayerNode?
        switch input {
        case .microphone: (node, player) = (engine.inputNode, nil)
        case .file(let url):
            let file = try AVAudioFile(forReading: url), new = AVAudioPlayerNode()
            engine.attach(new)
            try engine.connectNode(new, to: engine.mainMixerNode, format: file.processingFormat)
            engine.mainMixerNode.outputVolume = 0
            new.scheduleFile(file, at: nil, completionHandler: nil)
            (node, player) = (new, new)
        }
        let from = node.outputFormat(forBus: 0)
        guard from.sampleRate > 0, from.channelCount > 0, let ear = Ear(from: from, to: format) else { throw SpeechProblem.noMicrophone }
        let (sound, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
        try Self.tap(node, format: from, ear: ear) { buffer, level in
            continuation.yield(AnalyzerInput(buffer: buffer))
            feed.yield(.level(level))
        }
        engine.prepare()
        try engine.start()
        try player?.playAudio()
        // Headphones were connected, for example. What was said so far stays, and the next click starts anew.
        let change = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in Task { await self?.finish() } }
        running = Running(engine: engine, sound: continuation, change: change)
        return sound
    }

    /// Outside the actor, because macOS calls this on a thread of its own.
    private nonisolated static func tap(_ node: AVAudioNode, format: AVAudioFormat, ear: Ear, give: @escaping @Sendable (AVAudioPCMBuffer, Float) -> Void) throws {
        // A tenth of a second is the shortest that macOS supports.
        try node.installAudioTap(onBus: 0, bufferSize: AVAudioFrameCount(format.sampleRate / 10), format: format) { sound, _ in
            let buffer = AVAudioPCMBuffer(copying: sound)
            if let new = ear.take(buffer) { give(new, Ear.level(buffer)) }
        }
    }
}

/// Brings the sound of a microphone into the form that the recognition wants. Only the thread of the sound uses it.
private final class Ear: @unchecked Sendable {
    private let converter: AVAudioConverter, format: AVAudioFormat, ratio: Double

    init?(from: AVAudioFormat, to format: AVAudioFormat) {
        guard let converter = AVAudioConverter(from: from, to: format) else { return nil }
        // Otherwise the beginning is filled up, and the times drift.
        converter.primeMethod = .none
        (self.converter, self.format, ratio) = (converter, format, format.sampleRate / from.sampleRate)
    }

    func take(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let new = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 16) else { return nil }
        nonisolated(unsafe) var rest: AVAudioPCMBuffer? = buffer
        var problem: NSError?
        let status = converter.convert(to: new, error: &problem) { _, status in
            defer { rest = nil }
            status.pointee = rest == nil ? .noDataNow : .haveData
            return rest
        }
        return status == .error || new.frameLength == 0 ? nil : new
    }

    /// From silence (-50 dB) to loud speech (-12 dB). Exactly 0 only if there is no sound at all.
    static func level(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for index in 0..<Int(buffer.frameLength) { sum += samples[index * buffer.stride] * samples[index * buffer.stride] }
        guard sum > 0 else { return 0 }
        return min(max((10 * log10(sum / Float(buffer.frameLength)) + 50) / 38, 0.01), 1)
    }
}
