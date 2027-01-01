#if DEBUG
import AppKit
import AVFoundation
import Core
import Transforms
import Today

/// For the probes and tests only.
public actor SampleSystem: SystemSource {
    private var round = 0
    public init() {}

    public func reading() -> SystemReading {
        round += 1
        var reading = SystemReading()
        (reading.cpu, reading.gpu) = (round.isMultiple(of: 2) ? 0.34 : 0.28, 0.16)
        (reading.memoryTotal, reading.memoryUsed) = (19_327_352_832, 11_811_160_064)
        (reading.diskTotal, reading.diskFree, reading.swapUsed) = (494_000_000_000, 212_000_000_000, 644_245_094)
        (reading.down, reading.up, reading.read, reading.written) = (4_210_000, 86_000, 0, 23_900_000)
        return reading
    }
}

public actor SampleCalls: CallSource {
    private var isMuted = false
    public init() {}

    public func state() async -> CallState {
        var state = CallState()
        (state.microphone, state.canMute, state.isMuted, state.isCameraOn) = ("Sample", true, isMuted, true)
        guard await !ToolBox.probeIsNew else {
            state.isCameraOn = false
            return state
        }
        state.app = CallApp(bundleID: "com.apple.Safari", name: "Safari")
        return state
    }

    public func mute(_ isMuted: Bool) -> Bool {
        self.isMuted = isMuted
        return true
    }
}

/// Answers from here. No program is started.
actor SampleChat: ChatEngine {
    static let answer = "Sunlight holds **all colours**. Air scatters the *blue* part most, so the sky looks blue.\n\n- At noon the light takes a short way.\n- In the evening it takes a long one, and only red is left.\n\nIn code: `scatter ~ 1 / wavelength^4`"

    func prepare() async throws { if let problem = await ToolBox.probePlan { throw problem } }
    func close() {}

    func answer(_ question: String, earlier: [ChatMessage]) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { feed in
            let task = Task {
                try? await Task.sleep(for: .seconds(1.2))
                for word in Self.answer.split(separator: " ", omittingEmptySubsequences: false) {
                    guard (try? await Task.sleep(for: .milliseconds(45))) != nil else { break }
                    feed.yield(word + " ")
                }
                feed.finish()
            }
            feed.onTermination = { _ in task.cancel() }
        }
    }
}

/// Says one sentence, as the real one does it: words that still change, and then the finished phrase.
actor SampleSpeech: SpeechSource {
    private var saying: Task<Void, Never>?
    static let words = ["What", "What is", "What is the tallest", "What is the tallest mountain", "What is the tallest mountain in Europe"], sentence = "What is the tallest mountain in Europe?"

    func listen() -> AsyncThrowingStream<SpeechEvent, any Error> {
        let (events, feed) = AsyncThrowingStream.makeStream(of: SpeechEvent.self)
        let task = Task {
            feed.yield(.listening)
            for words in Self.words {
                for level in [0.3, 0.8, 0.5] as [Float] {
                    feed.yield(.level(level))
                    guard (try? await Task.sleep(for: .milliseconds(60))) != nil else { return feed.finish() }
                }
                feed.yield(.heard(Heard(text: words, isFinal: false)))
            }
            feed.yield(.heard(Heard(text: Self.sentence, isFinal: true)))
            while (try? await Task.sleep(for: .milliseconds(100))) != nil { feed.yield(.level(.random(in: 0.1...0.9))) }
            feed.finish()
        }
        feed.onTermination = { _ in task.cancel() }
        saying = task
        return events
    }
    func finish() {
        saying?.cancel()
        saying = nil
    }
}

struct SampleLimits: LimitSource {
    func isInstalled(_ agent: CodingAgent) -> Bool { true }
    func limits(of agent: CodingAgent) async throws -> [Limit] {
        try? await Task.sleep(for: .milliseconds(300))
        return switch agent {
        case .claude: [Limit(name: "5 hours", left: 0.62, resets: .now.addingTimeInterval(6540)), Limit(name: "Week", left: 0.81, resets: .now.addingTimeInterval(300_000))]
        case .codex: [Limit(name: "5 hours", left: 0.09, resets: .now.addingTimeInterval(1500)), Limit(name: "Week", left: 0.42, resets: .now.addingTimeInterval(200_000))]
        case .antigravity: [Limit(name: "Week", left: 0.79, resets: .now.addingTimeInterval(400_000))]
        }
    }
}

/// Never touches the sound of a real app.
actor SampleSound: SoundSource {
    private(set) var volumes: [String: Double] = [:]
    func apps() async -> [SoundingApp] {
        guard await !ToolBox.probeIsNew else { return [] }
        return [("com.apple.Music", "Music", true), ("com.apple.Safari", "Safari", true), ("com.apple.MobileSMS", "Messages", true), ("com.apple.podcasts", "Podcasts", false)].map { SoundingApp(bundleID: $0.0, name: $0.1, isPlaying: $0.2) }
    }
    func set(_ volume: Double, for bundleID: String) { volumes[bundleID] = volume }
    func problems() -> [String: SoundProblem] { [:] }
}

struct SampleMarkets: MarketSource {
    private static let all: [(symbol: String, name: String, kind: Quote.Kind, currency: String, price: Double, change: Double)] = [
        ("AAPL", "Apple Inc.", .share, "USD", 337.33, 0.0124), ("EURUSD=X", "EUR/USD", .currency, "USD", 1.0552, -0.0021), ("GC=F", "Gold Feb 27", .commodity, "USD", 3912.4, 0.0046), ("BTC-USD", "Bitcoin USD", .crypto, "USD", 88_243, -0.0312),
        ("NVDA", "NVIDIA Corporation", .share, "USD", 211.9, 0.021),
    ]

    func quote(_ symbol: String) -> Quote? {
        Self.all.first { $0.symbol == symbol }.map { one in
            let points: [Double] = (0..<60).map { step in
                let left: Double = 1 - Double(step) / 59, wave: Double = sin(Double(step) * 0.7 + one.price) * 0.004
                return one.price * (1 + left * (wave - one.change))
            }
            return Quote(symbol: one.symbol, name: one.name, kind: one.kind, currency: one.currency, price: one.price, change: one.change, points: points)
        }
    }

    func find(_ text: String) -> [Listing] { Self.all.filter { $0.name.localizedCaseInsensitiveContains(text) }.map { Listing(symbol: $0.symbol, name: $0.name, place: "NASDAQ") } }
}

struct SampleWeather: WeatherSource {
    static let place = WeatherPlace(name: "Lisbon", region: "Portugal", latitude: 38.72, longitude: -9.14)

    func find(_ name: String) -> [WeatherPlace] { [Self.place, WeatherPlace(name: "Lisbon", region: "Ohio, United States", latitude: 40.77, longitude: -80.77)] }

    func forecast(for place: WeatherPlace) -> Forecast {
        let hour = Calendar.current.dateInterval(of: .hour, for: .now)?.start ?? .now, day = Calendar.current.startOfDay(for: .now)
        let skies: [Sky] = [.showers, .rain, .cloudy, .fewClouds, .clear, .storm, .snow]
        let hours: [Forecast.Hour] = (0..<25).map { step in
            let warmth: Double = 15 + 4 * sin(Double(step) / 4)
            return .init(date: hour.addingTimeInterval(Double(step) * 3600), temperature: warmth, sky: skies[step / 4], isDay: step < 8, rain: step < 8 ? 0.6 : 0)
        }
        let days: [Forecast.Day] = (0..<7).map { step in
            let low = 9 + Double(step % 3), high = 16 + Double(step % 4) * 1.5
            return .init(date: day.addingTimeInterval(Double(step) * 86_400), low: low, high: high, sky: skies[step], rain: step < 2 ? 0.7 : 0.1)
        }
        return Forecast(now: .init(temperature: 16.4, feels: 15, humidity: 0.72, wind: 18, sky: .showers, isDay: true), hours: hours, days: days,
                        sunrise: day.addingTimeInterval(7.9 * 3600), sunset: day.addingTimeInterval(17.4 * 3600), zone: .current)
    }
}

/// A short film made here, for the converter.
public enum SampleFilm {
    public static func write(to url: URL, seconds: Int, side: Int = 480) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.jpeg, AVVideoWidthKey: side, AVVideoHeightKey: side])
        let frames = writer.inputPixelBufferReceiver(for: input, pixelBufferAttributes: nil)
        try writer.start()
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<seconds * 30 {
            var buffer: CVPixelBuffer?
            guard CVPixelBufferCreate(nil, side, side, kCVPixelFormatType_32BGRA, nil, &buffer) == kCVReturnSuccess, let buffer else { throw ConvertError.unwritable }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let base = CVPixelBufferGetBaseAddress(buffer) { memset(base, Int32(frame * 3 % 255), CVPixelBufferGetDataSize(buffer)) }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            // Made above and used nowhere else.
            nonisolated(unsafe) let done = buffer
            try await frames.append(CVReadOnlyPixelBuffer(unsafeBuffer: done), with: CMTime(value: CMTimeValue(frame), timescale: 30))
        }
        frames.finish()
        await writer.finishWriting()
        if let error = writer.error { throw error }
    }
}

actor SampleBanners: BannerSource {
    private var feed: AsyncStream<BannerEvent>.Continuation?
    private(set) var acts: [String] = []
    private var hidesAirDrop = false
    var isRead: Bool { feed != nil }

    func events() -> AsyncStream<BannerEvent> {
        let (events, feed) = AsyncStream.makeStream(of: BannerEvent.self)
        self.feed = feed
        return events
    }
    func stop() {
        feed?.finish()
        feed = nil
    }
    func hideAirDrop(_ isOn: Bool) { hidesAirDrop = isOn }
    func push(_ event: BannerEvent) {
        if hidesAirDrop, case .came(_, let banner) = event, banner.isFinishedAirDrop, let close = banner.close { return acts.append(close.split(separator: "\n").first.map(String.init) ?? "") }
        feed?.yield(event)
    }
    func act(_ id: UUID, _ action: String?) -> Bool {
        acts.append(action?.split(separator: "\n").first.map(String.init) ?? "press")
        return true
    }
}

public struct EmptyDay: DaySource {
    public init() {}
    public func access() -> CalendarAccess { .notAsked }
    public func ask() async -> CalendarAccess { .notAsked }
    public func events(in day: DateInterval) async -> [DayEvent] { [] }
}

extension ToolBox {
    /// As on the first day: nothing allowed, nothing written, nobody calls.
    private(set) static var probeIsNew = false

    public func probeBeNew() {
        Self.probeIsNew = true
        copies.setOn(false)
        prompter.write("")
    }

    public static func sample(settings: AppSettings, day: any DaySource, tray: Tray, realChats: Bool = false) -> ToolBox {
        settings.script = "Hello and welcome. Today I want to show you something small that lives in the notch. It knows my music, my files and my day. And now it also knows what I am about to say, right below the camera, so my eyes stay with you."
        // The agents get a home folder of their own, so nothing is written into the settings of the real ones.
        let home = FileManager.default.temporaryDirectory.appending(path: "notch-agents-\(getpid())")
        try? FileManager.default.removeItem(at: home)
        for folder in [".claude", ".codex", ".gemini"] { try? FileManager.default.createDirectory(at: home.appending(path: folder), withIntermediateDirectories: true) }
        probeSocket = home.appending(path: "s")
        // A clipboard of its own, and nothing is ever opened.
        let copies = CopyStore(board: .withUniqueName(), behaviour: { probeIsNew ? .ask : .alwaysAllow })
        let picture = CGContext(data: nil, width: 200, height: 160, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        picture?.setFillColor(CGColor(srgbRed: 0.36, green: 0.55, blue: 0.68, alpha: 1))
        picture?.fill(CGRect(x: 0, y: 0, width: 200, height: 160))
        picture?.setFillColor(CGColor(srgbRed: 0.96, green: 0.78, blue: 0.45, alpha: 1))
        picture?.fillEllipse(in: CGRect(x: 110, y: 70, width: 60, height: 60))
        copies.pretend(texts: ["Call the plumber before noon and ask about the kitchen", "#F4B393", "https://example.com/read/later", "func greet() {\n    print(\"Hi\")\n}", "#2B3A67", "Oat milk, lemons, rice"], image: picture?.makeImage())
        return ToolBox(settings: settings, system: SystemStore(source: SampleSystem()), copies: copies, calls: CallStore(source: SampleCalls(), day: day), prompter: PrompterStore(settings: settings),
                       chats: Assistant.allCases.map { realChats ? ChatStore($0) : ChatStore($0, engine: SampleChat(), app: ClaudeApp(isHere: { true }, open: { probeOpened.append($0.scheme ?? ""); return true })) },
                       weather: WeatherStore(settings: settings, source: SampleWeather()), markets: MarketStore(settings: settings, source: SampleMarkets()), converter: ConvertStore(tray: tray),
                       apps: LauncherStore(settings: settings, folders: [URL(filePath: "/System/Applications")]) { probeOpened.append($0) },
                       agents: AgentStore(link: AgentLink(home: home, program: Bundle.main.executableURL ?? home), server: AgentServer(path: probeSocket), askCodex: { await probeTrust }, openCodex: { probeOpened.append("Codex") }),
                       notices: NoticeStore(settings: settings, day: EmptyDay(), source: probeBanners, access: { asks in if asks { probeOpened.append("Accessibility") }; return probeIsAllowed }, openApp: { probeOpened.append($0) }, openLink: { probeOpened.append($0.absoluteString) }),
                       limits: LimitStore(source: SampleLimits()), sound: SoundStore(source: SampleSound(), openSettings: { probeOpened.append("Audio") }), voice: Dictation(source: SampleSpeech(), openSettings: { probeOpened.append("Microphone") }))
    }

    // For the probe only.
    public internal(set) static var probePointed: Tool?
    private static let probeBanners = SampleBanners()
    private static var probeIsAllowed = false
    public var probeLimits: Int { limits.entries.values.count { !$0.limits.isEmpty } }
    public var probeVolumes: [Double] { sound.rows.map(\.volume) }
    public var probeNotice: String? { notices.current?.title }
    public func probeAllowNotices() { Self.probeIsAllowed = true }
    /// As a banner of macOS, with the names its parts have there.
    @discardableResult public func probeBanner(_ app: String, _ title: String, _ text: String, isAlert: Bool = false, actions: [String] = []) async -> UUID {
        let id = UUID()
        if let banner = Banner(label: "\(app), \(title), \(text)", texts: [("title", title), ("body", text)], actions: actions.map { "Name:\($0)\nTarget:0x0\nSelector:(null)" }, isAlert: isAlert) { await Self.probeBanners.push(.came(id, banner)) }
        return id
    }
    public func probeEndBanner(_ id: UUID) async { await Self.probeBanners.push(.gone(id)) }
    public func probeActs() async -> [String] { await Self.probeBanners.acts }
    /// Watches the real Notification Center while a test notification comes, and tells how it is built. Says how long texts
    /// are, never what is in them. Needs the Accessibility permission for the last part.
    public static func probeRealBanner(write: (String) -> Void) async {
        func used() -> Double {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
        }
        let reader = BannerReader(), events = await reader.events()
        try? await Task.sleep(for: .seconds(1))
        let before = used()
        try? await Task.sleep(for: .seconds(8))
        write("INFO watching costs \(String(format: "%.2f", (used() - before) / 8 * 100)) % of one core")
        let isAllowed = AXIsProcessTrusted()
        write("INFO Accessibility is \(isAllowed ? "allowed" : "not allowed yet")")
        if isAllowed {
            let listening = Task { @MainActor () -> Banner? in
                for await event in events { if case .came(_, let banner) = event, banner.title == "Pinchkin test" { return banner } }
                return nil
            }
            let script = Process()
            (script.executableURL, script.arguments) = (URL(filePath: "/usr/bin/osascript"), ["-e", "display notification \"Reading works\" with title \"Pinchkin test\" subtitle \"Line two\""])
            try? script.run()
            try? await Task.sleep(for: .seconds(1.5))
            if let process = NSRunningApplication.runningApplications(withBundleIdentifier: BannerReader.program).first?.processIdentifier { BannerSearch.describe(process).forEach { write("INFO \($0)") } }
            try? await Task.sleep(for: .seconds(3))
            listening.cancel()
            let banner = await listening.value
            write("\(banner?.text == "Line two\nReading works" ? "PASS" : "FAIL") a real notification of macOS is read (\(banner.map { "app \($0.app), \($0.actions.map(\.title))" } ?? "nothing came"))")
        }
        await reader.stop()
        write("DONE")
    }
    /// Reads a window of this app that is built like the one of Notification Center, through the real interface of macOS.
    public static func probeReadOwnBanner() -> String? {
        BannerSearch.look(in: getpid()).first.map { "\($0.banner.app)|\($0.banner.title)|\($0.banner.text)|\($0.banner.actions.map(\.title).joined(separator: ","))" }
    }
    public private(set) static var probeSocket = URL(filePath: "/missing")
    public private(set) static var probeOpened: [String] = []
    public var probeForecast: Bool { weather.forecast != nil && !weather.isChoosing }
    public var probePrices: Int { markets.quotes.count }
    public var probeHasFavourite: Bool { settings.showsMarkets && markets.favourite != nil }
    public var probeHasPlace: Bool { weather.place != nil }
    public var probeListings: Int { markets.results.count }
    public var probeJobs: [String] { converter.jobs.map { "\($0.name) \($0.state)" } }
    public var probeProgress: Double? { converter.progress }
    public var probeConvertible: Int { converter.files.count }
    public var probeIsConnected: Bool { agents.states[.claude] == .on }
    private static var probeTrust = CodexTrust.needed
    public var probeCodex: String { agents.states[.codex] == .on ? "\(agents.trust)" : "off" }
    /// As if the user had trusted the entry in the sample Codex, which then writes its settings.
    public func probeTrustCodex() throws {
        Self.probeTrust = .given
        try Data().write(to: Self.probeSocket.deletingLastPathComponent().appending(path: ".codex/config.toml"))
    }
    /// Everything that can be seen on the closed notch and on the bench.
    public func probeFill() async {
        settings.showsMarkets = true
        settings.pinnedApps = ["com.apple.Safari", "com.apple.mail", "com.apple.iCal", "com.apple.Notes", "com.apple.Maps"]
        weather.query = "Lisbon"
        for _ in 0..<100 where weather.results.isEmpty { try? await Task.sleep(for: .milliseconds(20)) }
        weather.perform(.choose(0))
        follow()
    }
    public var probeState: String { "open \(open?.rawValue ?? "none"), copies \(copies.items.count), muted \(calls.state.isMuted), word \(prompter.word) of \(prompter.script.wordCount), playing \(prompter.isPlaying), draft \(probeDraft.count), messages \(probeMessages)" }
    public var probeIsMuted: Bool { calls.state.isMuted }
    public var probeWord: Int { prompter.word }
    /// As if the user had no paid plan of Claude.
    fileprivate(set) static var probePlan: ChatProblem?
    public func probeFreePlan(_ isFree: Bool) { Self.probePlan = isFree ? .free : nil }
    public var probeGoesToApp: Bool { chat?.goesToApp == true }
    public var probeHandedOver: Bool { chat?.note != nil && Self.probeOpened.last == "claude" }
    public var probeWriting: String { prompter.draft }
    public var probeIsUsed: Bool { copies.used != nil }
    private var chat: ChatStore? { chats[open?.assistant ?? .claude] }
    public var probeMessages: Int { chat?.messages.count ?? 0 }
    public var probeDraft: String { chat?.draft ?? "" }
    public var probeAnswer: String { chat?.messages.last { !$0.isMine }?.text ?? "" }
    public var probeIsAnswering: Bool { chat?.isAnswering ?? false }
    public var probeScript: String { prompter.settings.script }
}
#endif
