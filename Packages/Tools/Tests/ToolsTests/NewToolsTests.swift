import Synchronization
import AppKit
import AVFoundation
import Core
import CoreGraphics
import Foundation
import ImageIO
import DesignSystem
import Testing
import Today
@testable import Tools
import Transforms

private func folder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: "t-\(UUID().uuidString.prefix(8))")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

@MainActor private func newSettings() -> AppSettings { AppSettings(defaults: UserDefaults(suiteName: "tools-tests-\(UUID().uuidString)")!) }

@MainActor private func wait(_ seconds: Double = 5, until isTrue: () -> Bool) async {
    let end = ContinuousClock.now + .seconds(seconds)
    while !isTrue(), ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(10)) }
}

// MARK: Markets

private struct FixedMarkets: MarketSource {
    let quotes: [String: Quote]
    var fails = false
    func quote(_ symbol: String) throws -> Quote? { if fails { throw URLError(.notConnectedToInternet) } else { quotes[symbol] } }
    func find(_ text: String) throws -> [Listing] { [Listing(symbol: "AAPL", name: "Apple", place: ""), Listing(symbol: "MSFT", name: "Microsoft", place: "")] }
}

@Suite struct MarketTests {
    static func quote(_ symbol: String, _ kind: Quote.Kind = .share, name: String = "Name") -> Quote { Quote(symbol: symbol, name: name, kind: kind, currency: "USD", price: 10, change: 0.01, points: [1, 2]) }

    /// In the form that the service answered on 2027-01-01, with other numbers.
    @Test func readsAnAnswer() throws {
        let data = Data(#"{"chart":{"result":[{"meta":{"currency":"USD","symbol":"AAPL","instrumentType":"EQUITY","regularMarketPrice":101.0,"longName":"Apple Inc.","shortName":"Apple","chartPreviousClose":100.0,"previousClose":100.0},"timestamp":[1,2,3],"indicators":{"quote":[{"close":[100.0,null,101.0]}]}}],"error":null}}"#.utf8)
        let quote = try #require(try YahooMarkets.quote(from: data))
        #expect(quote.symbol == "AAPL" && quote.price == 101 && abs(quote.change - 0.01) < 1e-9 && quote.points == [100, 101] && quote.kind == .share && quote.isUp)
    }

    @Test func anUnknownSymbolIsNoError() throws {
        #expect(try YahooMarkets.quote(from: Data(#"{"chart":{"result":null,"error":{"code":"Not Found","description":"No data found"}}}"#.utf8)) == nil)
    }

    @Test func namesAreShort() {
        #expect(Self.quote("EURUSD=X", .currency).short == "EUR/USD" && Self.quote("BTC-USD", .crypto).short == "BTC" && Self.quote("GC=F", .commodity, name: "Gold Feb 27").short == "Gold" && Self.quote("^GSPC", .index).short == "GSPC")
    }

    @Test(arguments: [(1.05521, "1.0552"), (337.331, "337.33"), (88_243.4, "88,243")]) func pricesHaveTheDigitsTheyNeed(price: Double, text: String) { #expect(MarketRules.price(price, locale: Locale(identifier: "en_US")) == text) }

    @Test func thinningKeepsBothEnds() {
        let thin = MarketRules.thin((0..<400).map(Double.init))
        #expect(thin.count == 60 && thin.first == 0 && thin.last == 399)
    }

    @MainActor @Test func nothingIsAskedBeforeTheUserAgrees() async {
        let settings = newSettings(), store = MarketStore(settings: settings, source: FixedMarkets(quotes: ["AAPL": Self.quote("AAPL")]))
        store.setInView(list: true, bench: false)
        try? await Task.sleep(for: .milliseconds(60))
        #expect(store.quotes.isEmpty && !settings.showsMarkets)
        store.perform(.turnOn(true))
        await wait { !store.quotes.isEmpty }
        #expect(store.favourite?.symbol == "AAPL" && store.pinned == nil)
        store.perform(.pin(0))
        #expect(store.pinned?.symbol == "AAPL")
        store.perform(.remove(0))
        #expect(settings.marketPin == nil && !settings.marketSymbols.contains("AAPL"))
    }

    /// The switch in the settings is only about the closed notch.
    @MainActor @Test func theClosedNotchHasItsOwnSwitch() async {
        let settings = newSettings(), store = MarketStore(settings: settings, source: FixedMarkets(quotes: ["AAPL": Self.quote("AAPL")]))
        store.perform(.turnOn(true))
        #expect(settings.marketPin == nil)
        // Nobody looks at the open notch, so this alone has to load the price.
        store.perform(.onNotch(true))
        await wait { store.pinned != nil }
        #expect(store.pinned?.symbol == "AAPL")
        store.perform(.onNotch(false))
        #expect(store.pinned == nil && store.favourite?.symbol == "AAPL" && settings.showsMarkets)
    }

    @MainActor @Test func everyPriceCanBeRemoved() {
        let settings = newSettings(), store = MarketStore(settings: settings, source: FixedMarkets(quotes: [:]))
        store.perform(.turnOn(true))
        while !store.symbols.isEmpty { store.perform(.remove(0)) }
        store.perform(.remove(0))
        #expect(settings.marketSymbols.isEmpty && store.favourite == nil && settings.showsMarkets)
    }

    @MainActor @Test func theSamplesOfTheProbeHavePrices() async {
        let settings = newSettings(), store = MarketStore(settings: settings, source: SampleMarkets())
        settings.showsMarkets = true
        store.setInView(list: false, bench: true)
        await wait { !store.quotes.isEmpty }
        #expect(store.quotes.count == 1)
        store.setInView(list: true, bench: false)
        await wait { store.quotes.count == 4 }
        #expect(store.quotes.count == 4)
    }

    @MainActor @Test func oldPricesStayWithoutAConnection() async {
        let settings = newSettings(), store = MarketStore(settings: settings, source: FixedMarkets(quotes: [:], fails: true))
        await store.load(["AAPL"])
        #expect(store.isStale)
    }

    @MainActor @Test func theSearchLeavesOutWhatIsThere() async {
        let store = MarketStore(settings: newSettings(), source: FixedMarkets(quotes: [:]))
        store.query = "a"
        await wait { !store.results.isEmpty }
        #expect(store.results.map(\.symbol) == ["MSFT"])
        store.perform(.add(0))
        #expect(store.symbols.first == "MSFT" && store.query.isEmpty)
    }
}

// MARK: Weather

@Suite struct WeatherTests {
    static let answer = Data(#"{"timezone":"Europe/Lisbon","current":{"time":1798800000,"temperature_2m":15.2,"apparent_temperature":14.1,"relative_humidity_2m":80,"is_day":1,"weather_code":61,"wind_speed_10m":12.5},"hourly":{"time":[1798800000,1798803600],"temperature_2m":[15.2,null],"weather_code":[61,3],"precipitation_probability":[70,null],"is_day":[1,1]},"daily":{"time":[1798761600,1798848000],"weather_code":[61,0],"temperature_2m_max":[17.0,18.5],"temperature_2m_min":[9.5,8.0],"precipitation_probability_max":[90,5],"sunrise":[1798790000,1798876400],"sunset":[1798824000,1798910400]}}"#.utf8)

    @Test func readsAForecast() throws {
        let forecast = try OpenMeteo.forecast(from: Self.answer)
        #expect(forecast.now.sky == .rain && forecast.now.humidity == 0.8 && forecast.now.isDay)
        // An hour without a temperature is left out.
        #expect(forecast.hours.count == 1 && forecast.hours[0].rain == 0.7)
        #expect(forecast.days.count == 2 && forecast.days[1].sky == .clear && forecast.zone.identifier == "Europe/Lisbon" && forecast.sunset != nil)
    }

    @Test func readsPlaces() throws {
        let places = try OpenMeteo.places(from: Data(#"{"results":[{"id":1,"name":"Berlin","latitude":52.52,"longitude":13.41,"country":"Germany","admin1":"Berlin"},{"id":2,"name":"Berlin","latitude":44.4,"longitude":-71.1,"country":"United States","admin1":"New Hampshire"}]}"#.utf8))
        #expect(places.map(\.region) == ["Germany", "New Hampshire, United States"])
        #expect(try OpenMeteo.places(from: Data(#"{"generationtime_ms":0.5}"#.utf8)).isEmpty)
    }

    @Test func usesTheUnitOfTheUser() {
        #expect(WeatherText.temperature(20, locale: Locale(identifier: "de_DE")) == "20°" && WeatherText.temperature(20, locale: Locale(identifier: "en_US")) == "68°")
    }

    @MainActor @Test func aPlaceIsKeptAndNothingIsAskedWithoutOne() async {
        let settings = newSettings(), store = WeatherStore(settings: settings, source: SampleWeather())
        store.setInView(true)
        #expect(store.isChoosing && store.forecast == nil)
        store.query = "Lis"
        await wait { !store.results.isEmpty }
        store.perform(.choose(0))
        await wait { store.forecast != nil }
        #expect(!store.isChoosing && store.onNotch == nil)
        store.perform(.onNotch(true))
        #expect(store.onNotch != nil && WeatherStore(settings: settings, source: SampleWeather()).place == SampleWeather.place)
        store.perform(.change)
        store.stay()
        #expect(!store.isChoosing)
    }
}

// MARK: Converter

@Suite struct ConverterTests {
    @Test(arguments: [("a.PNG", [ConvertFormat.jpg, .tiff, .heic]), ("a.jpeg", [.png, .tiff, .heic]), ("a.heic", [.png, .jpg, .tiff]), ("b.mov", [.mp4]), ("b.mp4", []), ("c.pdf", []), ("d.svg", []), ("e", [])])
    func offersWhatIsPossible(name: String, formats: [ConvertFormat]) { #expect(ConvertRules.formats(forFile: name) == formats) }

    private func picture(in folder: URL, isClear: Bool) throws -> URL {
        let context = try #require(CGContext(data: nil, width: 60, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        if !isClear {
            context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 60, height: 40))
        }
        let url = folder.appending(path: "in.png"), target = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(target, try #require(context.makeImage()), [kCGImagePropertyOrientation: 6] as CFDictionary)
        #expect(CGImageDestinationFinalize(target))
        return url
    }

    @Test(arguments: [ConvertFormat.jpg, .tiff, .heic]) func convertsAPicture(format: ConvertFormat) throws {
        let folder = try folder(); defer { try? FileManager.default.removeItem(at: folder) }
        let source = try picture(in: folder, isClear: false), before = try Data(contentsOf: source), target = folder.appending(path: "out.\(format.rawValue)")
        try Converter.picture(source, to: target, as: format)
        let read = try #require(CGImageSourceCreateWithURL(target as CFURL, nil)), known = CGImageSourceCopyPropertiesAtIndex(read, 0, nil) as? [CFString: Any]
        #expect(CGImageSourceGetType(read) as String? == ConvertRules.type(of: format).identifier && CGImageSourceCreateImageAtIndex(read, 0, nil)?.width == 60)
        #expect(known?[kCGImagePropertyOrientation] as? Int == 6)
        #expect(try Data(contentsOf: source) == before)
    }

    /// JPEG has no transparency, and black would be wrong.
    @Test func clearBecomesWhiteInAJPEG() throws {
        let folder = try folder(); defer { try? FileManager.default.removeItem(at: folder) }
        let target = folder.appending(path: "out.jpg")
        try Converter.picture(picture(in: folder, isClear: true), to: target, as: .jpg)
        let image = try #require(CGImageSourceCreateWithURL(target as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        var pixel = [UInt8](repeating: 0, count: 4)
        CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        #expect(pixel[0] > 250 && pixel[1] > 250 && pixel[2] > 250)
    }

    @MainActor @Test func aFilmGoesThroughTheStore() async throws {
        let folder = try folder(); defer { try? FileManager.default.removeItem(at: folder) }
        let film = folder.appending(path: "film.mov")
        try await SampleFilm.write(to: film, seconds: 2, side: 320)
        let id = UUID(), broken = UUID(), bad = folder.appending(path: "bad.png")
        try Data("no picture".utf8).write(to: bad)
        var taken: [URL] = [], isPlayable = false, codec: CMFormatDescription.MediaSubType?
        let store = ConvertStore(tray: Tray(files: { [TrayFile(id: id, name: "film.mov", url: film, picture: nil), TrayFile(id: broken, name: "bad.png", url: bad, picture: nil)] }, add: { url in
            taken.append(url)
            isPlayable = (try? await AVURLAsset(url: url).load(.isPlayable)) ?? false
            codec = try? await AVURLAsset(url: url).loadTracks(withMediaType: .video).first?.load(.formatDescriptions).first?.mediaSubType
            return true
        }, pick: { _ in }))
        store.perform(.start([id, broken], .mp4))
        store.perform(.start([broken], .jpg))
        #expect(store.jobs.count == 2 && store.progress != nil)
        await wait(20) { store.progress == nil }
        #expect(taken.map(\.lastPathComponent) == ["film.mp4"] && isPlayable)
        // The source has single JPEG pictures, which most players would refuse.
        #expect(codec == .h264 || codec == .hevc)
        guard case .done(_, let after) = store.jobs.last?.state, case .failed = store.jobs.first?.state else { Issue.record("\(store.jobs)"); return }
        #expect(after > 0)
        // Nothing of ours stays behind.
        #expect(!FileManager.default.fileExists(atPath: taken[0].deletingLastPathComponent().path))
    }

    @MainActor @Test func aStoppedFilmNeverLands() async throws {
        let folder = try folder(); defer { try? FileManager.default.removeItem(at: folder) }
        let film = folder.appending(path: "film.mov"), id = UUID()
        try await SampleFilm.write(to: film, seconds: 6, side: 720)
        var taken = 0
        let store = ConvertStore(tray: Tray(files: { [TrayFile(id: id, name: "film.mov", url: film, picture: nil)] }, add: { _ in taken += 1; return true }, pick: { _ in }))
        store.perform(.start([id], .mp4))
        try await Task.sleep(for: .milliseconds(60))
        store.perform(.cancel(try #require(store.jobs.first?.id)))
        try await Task.sleep(for: .seconds(1))
        #expect(store.jobs.isEmpty && taken == 0)
    }
}

// MARK: Apps

@MainActor @Suite struct LauncherTests {
    @Test func findsPinsAndOpens() async {
        var opened: [String] = []
        let store = LauncherStore(settings: newSettings(), folders: [URL(filePath: "/System/Applications")]) { opened.append($0) }
        store.setInView(true)
        await wait { !store.all.isEmpty }
        #expect(store.all.contains { $0.id == "com.apple.calculator" } && store.all.contains { $0.id == "com.apple.Terminal" })
        store.query = "calcul"
        #expect(store.found.map(\.id) == ["com.apple.calculator"])
        store.perform(.pin(0))
        #expect(store.pinned == ["com.apple.calculator"] && store.found.isEmpty)
        store.perform(.open(0))
        store.perform(.open(5))
        #expect(opened == ["com.apple.calculator"] && store.launched.count == 1)
        store.perform(.unpin(0))
        #expect(store.pinned.isEmpty)
    }

    @Test func theRowHasAnEnd() async {
        let store = LauncherStore(settings: newSettings(), folders: [URL(filePath: "/System/Applications")]) { _ in }
        store.setInView(true)
        await wait { !store.all.isEmpty }
        for _ in 0..<20 { store.perform(.pin(0)) }
        #expect(store.pinned.count == LauncherStore.limit && CGFloat(LauncherStore.limit) * 46 + BenchLayout.dock <= BenchLayout.width + 4)
    }
}

// MARK: Agents

@Suite struct KeptJSONTests {
    @Test func keepsOrderAndSpelling() throws {
        let text = "{\n  \"z\": 1.50,\n  \"a\": \"caf\\u00e9 \\/ \\\"x\\\"\",\n  \"list\": [\n    true,\n    {}\n  ],\n  \"empty\": []\n}"
        #expect(try KeptJSON(Data(text.utf8)).text() == text)
    }

    @Test(arguments: ["{", "{\"a\":}", "{\"a\":1} x", "// note\n{}", ""]) func refusesWhatIsBroken(text: String) { #expect(throws: (any Error).self) { try KeptJSON(Data(text.utf8)) } }
}

@Suite struct AgentLinkTests {
    private func link() throws -> AgentLink { AgentLink(home: try folder(), program: URL(filePath: "/Applications/It's here.app/Contents/MacOS/Pinchkin")) }

    private func put(_ text: String, at url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    /// Hooks of other programs and all other settings must survive, in their order.
    @Test(arguments: [CodingAgent.claude, .codex]) func addsOneEntryAndTakesOnlyThatOut(agent: CodingAgent) throws {
        let link = try link(); defer { try? FileManager.default.removeItem(at: link.home) }
        #expect(link.state(agent) == .missing)
        let old = "{\n  \"model\": \"opus\",\n  \"hooks\": {\n    \"Stop\": [\n      {\n        \"hooks\": []\n      }\n    ],\n    \"PermissionRequest\": [\n      {\n        \"matcher\": \"Bash\",\n        \"hooks\": [\n          {\n            \"type\": \"command\",\n            \"command\": \"other.sh\"\n          }\n        ]\n      }\n    ]\n  },\n  \"b\": 1\n}\n"
        try put(old, at: link.file(agent))
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: link.file(agent).path)
        #expect(link.state(agent) == .off)
        try link.set(agent, on: true)
        try link.set(agent, on: true)
        #expect(link.state(agent) == .on)
        let all = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: link.file(agent))) as? [String: Any]), groups = try #require((all["hooks"] as? [String: Any])?["PermissionRequest"] as? [[String: Any]])
        #expect(groups.count == 2)
        let hook = try #require((groups[1]["hooks"] as? [[String: Any]])?.first)
        #expect(hook["type"] as? String == "command" && hook["timeout"] as? Int == 130 && hook["command"] as? String == link.command(agent))
        #expect(try FileManager.default.attributesOfItem(atPath: link.file(agent).path)[.posixPermissions] as? Int == 0o600)
        try link.set(agent, on: false)
        #expect(try String(contentsOf: link.file(agent), encoding: .utf8) == old)
    }

    @Test func antigravityHasItsOwnForm() throws {
        let link = try link(); defer { try? FileManager.default.removeItem(at: link.home) }
        try put("{\n  \"superset\": {}\n}\n", at: link.file(.antigravity))
        try link.set(.antigravity, on: true)
        let all = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: link.file(.antigravity))) as? [String: Any])
        #expect(link.state(.antigravity) == .on && ((all["pinchkin"] as? [String: Any])?["PreToolUse"] as? [[String: Any]])?.first?["matcher"] as? String == "run_command|call_mcp_tool|mcp_.*")
        try link.set(.antigravity, on: false)
        #expect(try String(contentsOf: link.file(.antigravity), encoding: .utf8) == "{\n  \"superset\": {}\n}\n")
    }

    @Test func aBrokenFileIsLeftAlone() throws {
        let link = try link(); defer { try? FileManager.default.removeItem(at: link.home) }
        for text in ["{ \"a\": 1, // mine\n}", "[]", "{\"hooks\": 3}"] {
            try put(text, at: link.file(.claude))
            #expect(throws: AgentLink.Failure.unreadable) { try link.set(.claude, on: true) }
            #expect(try String(contentsOf: link.file(.claude), encoding: .utf8) == text)
        }
    }

    @Test func aLinkedFileStaysALink() throws {
        let link = try link(); defer { try? FileManager.default.removeItem(at: link.home) }
        let real = link.home.appending(path: "dotfiles/settings.json")
        try put("{}", at: real)
        try FileManager.default.createDirectory(at: link.home.appending(path: ".claude"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link.file(.claude), withDestinationURL: real)
        try link.set(.claude, on: true)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.file(.claude).path) == real.path && String(contentsOf: real, encoding: .utf8).contains("--agent-hook claude"))
    }

    /// The command has to be harmless once the app is gone, also with a quote in its path.
    @Test func theCommandDoesNothingWithoutTheApp() throws {
        let shell = Process(), output = Pipe()
        (shell.executableURL, shell.arguments, shell.standardOutput, shell.standardError) = (URL(filePath: "/bin/sh"), ["-c", try link().command(.claude)], output, output)
        try shell.run()
        shell.waitUntilExit()
        #expect(shell.terminationStatus == 0 && output.fileHandleForReading.availableData.isEmpty)
    }
}

@Suite struct AgentRequestTests {
    @Test func readsTheQuestionOfEachAgent() throws {
        let claude = try #require(AgentRequest(agent: .claude, event: Data(#"{"cwd":"/Users/me/site","tool_name":"Bash","tool_input":{"command":"ls -la","description":"List"}}"#.utf8)))
        #expect(claude.title == "Run a command" && claude.detail == "ls -la" && claude.reason == "List" && claude.folder == "site")
        let edit = try #require(AgentRequest(agent: .claude, event: Data(#"{"cwd":"/a","tool_name":"Edit","tool_input":{"file_path":"/a/b.txt","old_string":"1","new_string":"2"}}"#.utf8)))
        #expect(edit.title == "Change a file" && edit.detail.hasPrefix("/a/b.txt\n") && edit.detail.contains("new_string"))
        let gravity = try #require(AgentRequest(agent: .antigravity, event: Data(#"{"cwd":"/a/b","toolCall":{"id":"1","name":"run_command","args":{"CommandLine":"npm test"}}}"#.utf8)))
        #expect(gravity.title == "Run a command" && gravity.detail == "npm test")
    }

    @Test func questionsWithOtherAnswersAreNotForUs() {
        for tool in ["AskUserQuestion", "ExitPlanMode"] { #expect(AgentRequest(agent: .claude, event: Data(#"{"tool_name":"\#(tool)","tool_input":{}}"#.utf8)) == nil) }
        #expect(AgentRequest(agent: .claude, event: Data("nothing".utf8)) == nil)
    }

    /// A command must not be able to look like another one.
    @Test func hiddenCharactersShow() { #expect(AgentRequest.visible("rm \u{202E}x\u{200B}\u{1B}[8m\r\nok") == "rm \u{FFFD}x\u{FFFD}\u{FFFD}[8m\u{FFFD}\nok") }

    @Test func answersAreWhatTheAgentsUnderstand() throws {
        for agent in CodingAgent.allCases {
            for answer in [AgentAnswer.allow, .deny] {
                let all = try #require(JSONSerialization.jsonObject(with: Data(AgentRequest.reply(answer, to: agent).utf8)) as? [String: Any])
                if agent == .antigravity { #expect(all["decision"] as? String == (answer == .allow ? "auto_approve" : "deny")) } else {
                    let output = try #require(all["hookSpecificOutput"] as? [String: Any])
                    #expect(output["hookEventName"] as? String == "PermissionRequest" && (output["decision"] as? [String: Any])?["behavior"] as? String == (answer == .allow ? "allow" : "deny"))
                }
            }
        }
        #expect(AgentRequest.reply(.askThere, to: .claude).isEmpty && AgentRequest.reply(.askThere, to: .antigravity) == "{}")
    }
}

@MainActor @Suite struct AgentLineTests {
    private func store() throws -> (AgentStore, URL) {
        let home = try folder(), socket = home.appending(path: "s")
        return (AgentStore(link: AgentLink(home: home, program: home), server: AgentServer(path: socket), askCodex: { .unknown }, openCodex: {}), socket)
    }

    private func ask(_ agent: CodingAgent, _ socket: URL, _ command: String) -> Task<String?, Never> {
        let event = Data(#"{"tool_name":"Bash","tool_input":{"command":"\#(command)"},"cwd":"/x"}"#.utf8)
        // Waits for the answer, so it must not stand on one of Swift's threads.
        return Task { await withCheckedContinuation { done in Thread.detachNewThread { done.resume(returning: AgentHelper.ask(agent, event, at: socket)) } } }
    }

    @Test func questionsAndAnswersGoThrough() async throws {
        let (store, socket) = try store(); defer { store.stop() }
        var waiting: [Bool] = []
        store.onWaiting = { waiting.append($0) }
        store.start()
        await wait { FileManager.default.fileExists(atPath: socket.path) }
        #expect(try FileManager.default.attributesOfItem(atPath: socket.path)[.posixPermissions] as? Int == 0o600)
        let first = ask(.claude, socket, "one")
        await wait { store.waiting == 1 }
        let second = ask(.codex, socket, "two")
        await wait { store.waiting == 2 }
        #expect(store.requests.map(\.detail) == ["one", "two"])
        store.perform(.answer(store.requests[1].id, .deny))
        #expect(await second.value?.contains(#""behavior":"deny""#) == true)
        store.perform(.answer(store.requests[0].id, .allow))
        #expect(await first.value?.contains(#""behavior":"allow""#) == true)
        // Every question is reported, so that each can open the notch.
        #expect(waiting == [true, true, false] && store.allowed == 1 && store.denied == 1)
    }

    @Test func stoppingLeavesTheQuestionToTheAgent() async throws {
        let (store, socket) = try store()
        store.start()
        await wait { FileManager.default.fileExists(atPath: socket.path) }
        let question = ask(.claude, socket, "one")
        await wait { store.waiting == 1 }
        store.stop()
        #expect(await question.value == nil)
        #expect(!FileManager.default.fileExists(atPath: socket.path))
        // Without the app there is no answer either, and it comes at once.
        #expect(await ask(.claude, socket, "two").value == nil)
    }

    /// Opening the line once changed the rights of everything that was made at the same moment.
    @Test func openingTheLineLeavesOtherFilesAlone() async throws {
        let home = try folder(); defer { try? FileManager.default.removeItem(at: home) }
        let making = Task.detached {
            (0..<3000).filter { number in
                let place = home.appending(path: "f\(number)")
                try? FileManager.default.createDirectory(at: place, withIntermediateDirectories: false)
                return (try? FileManager.default.attributesOfItem(atPath: place.path)[.posixPermissions] as? Int) != 0o755
            }.count
        }
        let servers = (0..<300).map { AgentServer(path: home.appending(path: "s\($0)")) }
        for server in servers { server.start(); await Task.yield() }
        #expect(await making.value == 0)
        servers.forEach { $0.stop() }
    }

    @Test func nonsenseIsDropped() async throws {
        let (store, socket) = try store(); defer { store.stop() }
        store.start()
        await wait { FileManager.default.fileExists(atPath: socket.path) }
        let answer = await Task { await withCheckedContinuation { done in Thread.detachNewThread { done.resume(returning: AgentHelper.ask(.claude, Data("nonsense".utf8), at: socket)) } } }.value
        #expect(answer == nil && store.waiting == 0)
    }
}

@MainActor @Suite struct BenchLayoutTests {
    @Test func nothingOverlaps() {
        let places = Tool.allCases.map(BenchLayout.rect)
        for (index, place) in places.enumerated() {
            #expect(CGRect(x: 0, y: 0, width: BenchLayout.width, height: BenchLayout.height).insetBy(dx: -0.01, dy: -0.01).contains(place))
            for other in places[(index + 1)...] { #expect(!place.insetBy(dx: 0.01, dy: 0.01).intersects(other)) }
        }
    }

    @Test func aTapFindsTheLineOfTheDrum() {
        #expect(Drum.line(at: Drum.focus) == 0 && Drum.line(at: Drum.focus + Drum.radius * sin(Drum.step * 3)) == 3 && Drum.line(at: 20) == -1 && Drum.line(at: 9999) > 5)
    }

    /// The liquid reaches one wave to each side of the ball. It must cover the ball from the start to the end of a run.
    @Test(arguments: [-250.0, -54, -53, -1, 0, 1, 20, 53, 54, 107, 380]) func theWaveNeverShowsItsEnd(shown: Double) {
        for direction in [1.0, -1.0] {
            let start = OrbView.start(shown, direction: direction, wave: 54), end = start + direction * 54
            #expect(abs(start) <= 54 && abs(end) <= 54)
            #expect(abs(((start - shown) / 54).rounded() * 54 - (start - shown)) < 0.0001)
        }
    }
}

/// Asks the real services, one small question each. Only on request: `LIVE=1 swift test --filter LiveServices`.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["LIVE"] == "1")) struct LiveServicesTests {
    @Test(arguments: ["AAPL", "EURUSD=X", "GC=F", "BTC-USD"]) func yahooAnswers(symbol: String) async throws {
        let quote = try #require(await YahooMarkets().quote(symbol))
        print("LIVE", quote.short, MarketRules.price(quote.price), MarketRules.change(quote.change), quote.points.count)
        #expect(quote.price > 0 && quote.points.count > 1)
    }

    @Test func yahooFinds() async throws {
        let found = try await YahooMarkets().find("nvidia")
        print("LIVE", found.map(\.symbol))
        #expect(found.contains { $0.symbol == "NVDA" })
    }

    @Test func openMeteoAnswers() async throws {
        let place = try #require(await OpenMeteo().find("Lisbon").first)
        let forecast = try await OpenMeteo().forecast(for: place)
        print("LIVE", place.name, WeatherText.temperature(forecast.now.temperature), forecast.now.sky.title)
        #expect((-60...60).contains(forecast.now.temperature))
    }
}

/// The real Claude Code asks the real helper. Two short questions, which count against the user's plan, and no settings of the user are touched:
/// `LIVE_CLAUDE=<claude> APP=<Pinchkin.app, built with DEBUG> swift test --filter LiveClaude`.
@MainActor @Suite(.enabled(if: ProcessInfo.processInfo.environment["LIVE_CLAUDE"] != nil)) struct LiveClaudeTests {
    @Test(arguments: [AgentAnswer.allow, .deny]) func asksInTheNotch(answer: AgentAnswer) async throws {
        let environment = ProcessInfo.processInfo.environment
        let claude = try #require(environment["LIVE_CLAUDE"]), app = try #require(environment["APP"])
        let home = try folder(), socket = home.appending(path: "s"), made = home.appending(path: "made-by-claude")
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home.appending(path: ".claude"), withIntermediateDirectories: true)
        let link = AgentLink(home: home, program: URL(filePath: app).appending(path: "Contents/MacOS/Pinchkin"))
        let store = AgentStore(link: link, server: AgentServer(path: socket))
        store.start()
        defer { store.stop() }
        store.perform(.connect(.claude))

        let run = Process()
        run.executableURL = URL(filePath: claude)
        run.arguments = ["-p", "Use the Bash tool once to run exactly: touch made-by-claude. If it is refused, stop and say so.",
                         "--model", "haiku", "--permission-mode", "default", "--setting-sources", "", "--no-session-persistence", "--settings", link.file(.claude).path(percentEncoded: false)]
        run.currentDirectoryURL = home
        run.environment = environment.merging(["NOTCH_AGENT_SOCKET": socket.path(percentEncoded: false)]) { $1 }
        run.standardInput = FileHandle.nullDevice
        let output = Pipe()
        run.standardOutput = output
        try run.run()
        defer { if run.isRunning { run.terminate() } }
        await wait(60) { store.waiting > 0 || !run.isRunning }
        let request = try #require(store.requests.first)
        print("LIVE", request.agent, request.title, request.detail)
        store.perform(.answer(request.id, answer))
        await wait(60) { !run.isRunning }
        print("LIVE", answer, String(decoding: output.fileHandleForReading.availableData, as: UTF8.self).prefix(300))
        #expect(!run.isRunning && FileManager.default.fileExists(atPath: made.path(percentEncoded: false)) == (answer == .allow))
    }
}

private actor SampleCodex {
    var trust = CodexTrust.needed, asked = 0
    func ask() -> CodexTrust { asked += 1; return trust }
    func set(_ new: CodexTrust) { trust = new }
}

@MainActor @Suite struct CodexTrustTests {
    private func answer(_ status: String, isEnabled: Bool = true, event: String = "permissionRequest", command: String = "'/A/Pinchkin' --agent-hook codex || true") -> Data {
        Data(#"{"id":2,"result":{"data":[{"cwd":"/","errors":[],"warnings":[],"hooks":[{"eventName":"permissionRequest","command":"other codex","enabled":true,"trustStatus":"trusted"},{"eventName":"sessionStart","handlerType":"prompt"},{"eventName":"\#(event)","command":"\#(command)","enabled":\#(isEnabled),"trustStatus":"\#(status)"}]}]}}"#.utf8)
    }

    @Test func onlyTrustInOurEntryCounts() {
        #expect(CodexTrust.read(answer("trusted")) == .given && CodexTrust.read(answer("managed")) == .given)
        #expect(CodexTrust.read(answer("untrusted")) == .needed && CodexTrust.read(answer("modified")) == .needed && CodexTrust.read(answer("trusted", isEnabled: false)) == .needed)
        // Another program's entry is trusted, ours is not there.
        #expect(CodexTrust.read(answer("trusted", event: "stop")) == .unknown && CodexTrust.read(answer("trusted", command: "x")) == .unknown)
        #expect(CodexTrust.read(Data(#"{"id":2,"error":{"code":-32601,"message":"no"}}"#.utf8)) == .unknown)
    }

    @Test func theTrustShowsAsSoonAsCodexHasIt() async throws {
        let home = try folder(); defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home.appending(path: ".codex"), withIntermediateDirectories: true)
        let codex = SampleCodex()
        var opened = 0
        let store = AgentStore(link: AgentLink(home: home, program: home), server: AgentServer(path: home.appending(path: "s")), askCodex: { await codex.ask() }, openCodex: { opened += 1 })
        store.setInView(true, page: true)
        #expect(!store.isConnected(.codex))
        store.perform(.connect(.codex))
        await wait { store.trust == .needed }
        #expect(store.states[.codex] == .on && !store.isConnected(.codex) && !store.isAskingCodex)
        store.perform(.openCodex)
        #expect(opened == 1)
        await codex.set(.given)
        // Nothing has changed on disk, so Codex is left alone.
        try await Task.sleep(for: .seconds(1.3))
        #expect(await codex.asked == 1)
        try Data("trusted".utf8).write(to: home.appending(path: ".codex/config.toml"))
        await wait { store.isConnected(.codex) }
        #expect(store.isConnected(.codex))
        store.perform(.disconnect(.codex))
        #expect(!store.isConnected(.codex) && store.trust == .unknown)
        store.setInView(false, page: false)
    }

    @Test func theWindowRunsCodexFromAnyPlace() throws {
        let home = try folder(); defer { try? FileManager.default.removeItem(at: home) }
        let place = home.appending(path: "It's here"), program = place.appending(path: "codex")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        try Data("#!/bin/sh\necho started in \"$PWD\"\n".utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: program.path)
        let run = Process(), output = Pipe()
        (run.executableURL, run.arguments, run.standardOutput, run.standardError) = (URL(filePath: "/bin/zsh"), ["-fc", CodexTrust.script(program: program, folder: place)], output, FileHandle.nullDevice)
        try run.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(text.contains("/hooks") && text.contains("started in") && text.contains("It's here"))
    }

    /// Only reads: `LIVE_CODEX=1 swift test --filter CodexTrust`. With `LIVE_CODEX=window` it also opens the window.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LIVE_CODEX"] != nil)) func theRealCodexAnswers() async {
        let start = ContinuousClock.now
        print("LIVE", await CodexTrust.ask(), ContinuousClock.now - start)
        if ProcessInfo.processInfo.environment["LIVE_CODEX"] == "window" { CodexTrust.openWindow() }
    }
}

// MARK: Bench

@Suite struct BenchTests {
    @Test func everyToolIsFoundInItsMiddle() {
        for tool in Tool.allCases where tool != .apps { #expect(BenchLayout.tool(at: CGPoint(x: BenchLayout.rect(of: tool).midX, y: BenchLayout.rect(of: tool).midY)) == tool) }
    }

    @Test func nothingFlickersBetweenTwoTools() {
        let first = BenchLayout.rect(of: .system)
        #expect(stride(from: first.minX, to: BenchLayout.width, by: 0.5).allSatisfy { BenchLayout.tool(at: CGPoint(x: $0, y: first.midY)) != nil })
    }

    @Test func outsideAndInTheRowOfAppsThereIsNone() {
        #expect([CGPoint(x: 200, y: -10), CGPoint(x: -10, y: 50), CGPoint(x: BenchLayout.width + 10, y: 50), CGPoint(x: 200, y: BenchLayout.height - 10)].allSatisfy { BenchLayout.tool(at: $0) == nil })
    }
}

// MARK: Notifications

private struct OneMeeting: DaySource {
    let event: DayEvent
    var allowed = CalendarAccess.allowed
    func access() -> CalendarAccess { allowed }
    func ask() async -> CalendarAccess { allowed }
    func events(in day: DateInterval) async -> [DayEvent] { [event] }
}

@MainActor private final class Opened {
    var items: [String] = []
}

@Suite struct NoticeTests {
    private func banner(_ app: String, _ title: String, _ text: String, isAlert: Bool = false, actions: [String] = []) throws -> Banner {
        try #require(Banner(label: "\(app), \(title), \(text)", texts: [("title", title), ("body", text)], actions: actions, isAlert: isAlert))
    }

    @Test func readsABanner() throws {
        let read = try #require(Banner(label: "Messages, Ana, Group, Lunch?", texts: [("date", "now"), ("title", "Ana"), ("subtitle", "Group"), ("body", "Lunch?")],
                                       actions: ["AXPress", "Name:Reply\nTarget:0x0\nSelector:(null)", "Name:Close\nTarget:0x0\nSelector:(null)"], isAlert: false))
        #expect(read.app == "Messages" && read.title == "Ana" && read.text == "Group\nLunch?" && read.actions == [.init(title: "Reply", name: "Name:Reply\nTarget:0x0\nSelector:(null)")])
    }

    /// In case macOS gives the lines other names.
    @Test func readsABannerWithoutNames() throws {
        let read = try #require(Banner(label: "Mail, Invoice, Attached", texts: [("", "Invoice"), ("", "Attached")], actions: [], isAlert: false))
        #expect(read.app == "Mail" && read.title == "Invoice" && read.text == "Attached")
        #expect(Banner(label: "", texts: [], actions: [], isAlert: false) == nil)
    }

    @MainActor private func store(day: any DaySource = EmptyDay(), source: SampleBanners = SampleBanners(), isAllowed: Bool = true, opened: Opened = Opened()) -> NoticeStore {
        NoticeStore(settings: newSettings(), day: day, source: source, access: { _ in isAllowed }, openApp: { opened.items.append($0) }, openLink: { opened.items.append($0.absoluteString) })
    }

    /// The reading begins a moment after it is switched on.
    @MainActor private func push(_ event: BannerEvent, _ source: SampleBanners) async {
        while await !source.isRead { try? await Task.sleep(for: .milliseconds(5)) }
        await source.push(event)
    }

    @MainActor @Test func nothingIsReadBeforeTheUserAgrees() async throws {
        let source = SampleBanners(), store = store(source: source)
        store.start()
        try await Task.sleep(for: .milliseconds(50))
        #expect(await !source.isRead && !store.settings.showsNotices)
    }

    @Test func onlyAFinishedAirDropIsMeant() throws {
        let close = "Name:Close\nTarget:0x0\nSelector:(null)", show = "Name:Show in Finder\nTarget:0x0\nSelector:(null)"
        let done = try banner("AirDrop", "AirDrop Complete", "Received a photo", actions: ["AXPress", show, close])
        #expect(done.isFinishedAirDrop && done.close == close && done.actions.map(\.title) == ["Show in Finder"])
        #expect(try !banner("AirDrop", "AirDrop", "Ana would like to share a photo", isAlert: true, actions: ["Name:Accept", "Name:Decline", close]).isFinishedAirDrop)
        #expect(try !banner("AirDrop", "AirDrop Complete", "", actions: ["Name:Accept"]).isFinishedAirDrop)
        #expect(try !banner("AirDrop", "AirDrop", "Receiving a photo", actions: ["Name:Cancel"]).isFinishedAirDrop)
        #expect(try !banner("Mail", "Invoice", "AirDrop Complete").isFinishedAirDrop)
    }

    @MainActor @Test func closesTheNoticeOfAirDropWithoutShowingOthers() async throws {
        let source = SampleBanners(), store = store(source: source), close = "Name:Close\nTarget:0x0"
        store.hideAirDrop(true)
        await push(.came(UUID(), try banner("AirDrop", "AirDrop Complete", "Received a photo", actions: [close])), source)
        await push(.came(UUID(), try banner("Mail", "Invoice", "Attached")), source)
        try await Task.sleep(for: .milliseconds(50))
        #expect(await source.acts == ["Name:Close"])
        #expect(store.all.isEmpty)
        // Both at once, and each goes on without the other.
        store.perform(.turnOn(true))
        await push(.came(UUID(), try banner("AirDrop", "AirDrop Complete", "Received a photo", actions: [close])), source)
        await push(.came(UUID(), try banner("Mail", "Invoice", "Attached")), source)
        await wait { store.current != nil }
        #expect(store.all.map(\.title) == ["Invoice"])
        store.perform(.turnOn(false))
        #expect(await source.isRead)
        store.hideAirDrop(false)
        for _ in 0..<200 where await source.isRead { try await Task.sleep(for: .milliseconds(5)) }
        #expect(await !source.isRead)
    }

    /// The real Notification Center with a notification that has the title of AirDrop. Needs the Accessibility permission for the terminal.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LIVE_NOTICES"] != nil), .timeLimit(.minutes(1))) func closesARealNotice() async throws {
        let reader = BannerReader(), events = await reader.events(), came = Mutex<[String]>([])
        await reader.hideAirDrop(true)
        let listening = Task { for await event in events { if case .came(_, let banner) = event { came.withLock { $0.append("\(banner.title), \(banner.text)") } } } }
        try await Task.sleep(for: .seconds(1))
        func seen() -> Bool {
            let process = NSRunningApplication.runningApplications(withBundleIdentifier: BannerReader.program).first?.processIdentifier
            return (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []).contains { $0[kCGWindowOwnerPID as String] as? pid_t == process && $0[kCGWindowLayer as String] as? Int ?? 0 > 0 }
        }
        for (title, isClosed) in [("AirDrop Complete", true), ("Pinchkin test", false)] {
            let script = Process()
            (script.executableURL, script.arguments) = (URL(filePath: "/usr/bin/osascript"), ["-e", "display notification \"Received a photo\" with title \"\(title)\""])
            try script.run()
            var first: ContinuousClock.Instant?, last: ContinuousClock.Instant?
            let end = ContinuousClock.now + .seconds(4)
            while ContinuousClock.now < end {
                if seen() { (first, last) = (first ?? .now, .now) }
                try await Task.sleep(for: .milliseconds(5))
            }
            let shown = first.flatMap { first in last.map { first.duration(to: $0) } } ?? .zero
            print("SHOWN", title, shown)
            #expect(isClosed ? shown < .seconds(1) : shown > .seconds(2))
        }
        listening.cancel()
        await reader.stop()
        #expect(came.withLock { $0 } == ["Pinchkin test, Received a photo"])
    }

    @MainActor @Test func theNewestIsOnTopAndAnAlertStays() async throws {
        let source = SampleBanners(), store = store(source: source), call = UUID(), mail = UUID()
        store.perform(.turnOn(true))
        await push(.came(call, try banner("FaceTime", "Ana", "Video", isAlert: true)), source)
        await push(.came(mail, try banner("Mail", "Invoice", "Attached")), source)
        await wait { store.all.count == 2 }
        #expect(store.current?.title == "Invoice")
        await push(.gone(mail), source)
        await wait { store.all.count == 1 }
        #expect(store.current?.title == "Ana" && store.current?.isAlert == true)
        store.perform(.turnOn(false))
        #expect(store.current == nil)
    }

    @MainActor @Test func whatIsPointedAtStays() async throws {
        let source = SampleBanners(), store = store(source: source), id = UUID()
        store.perform(.turnOn(true))
        await push(.came(id, try banner("Mail", "Invoice", "Attached")), source)
        await wait { store.current != nil }
        store.hold(true)
        await push(.gone(id), source)
        try await Task.sleep(for: .milliseconds(80))
        #expect(store.current != nil)
        store.hold(false)
        #expect(store.current == nil)
    }

    @MainActor @Test func offAndOnAgainStillReads() async throws {
        let source = SampleBanners(), store = store(source: source)
        store.perform(.turnOn(true))
        while await !source.isRead { try await Task.sleep(for: .milliseconds(5)) }
        store.perform(.turnOn(false))
        store.perform(.turnOn(true))
        try await Task.sleep(for: .milliseconds(100))
        await push(.came(UUID(), try banner("Mail", "Invoice", "Attached")), source)
        await wait { store.current != nil }
        #expect(store.current?.title == "Invoice")
    }

    @MainActor @Test func aMeetingBringsItsLinkOnce() async throws {
        let now = Date.now, link = try #require(URL(string: "https://meet.google.com/abc"))
        let event = DayEvent(id: "1", title: "Plan", start: now.addingTimeInterval(50), end: now.addingTimeInterval(3600), color: RGB(hex: 0x3366CC), link: link)
        let opened = Opened(), store = store(day: OneMeeting(event: event), opened: opened)
        await store.lookForMeeting(at: now.addingTimeInterval(-600))
        #expect(store.current == nil)
        await store.lookForMeeting(at: now)
        await store.lookForMeeting(at: now)
        #expect(store.all.count == 1 && store.current?.title == "Plan" && store.current?.actions == ["Join"])
        store.perform(.press(try #require(store.current).id, 0))
        #expect(opened.items == ["https://meet.google.com/abc"] && store.current == nil)
    }

    @MainActor @Test func theCalendarIsNotAskedForIt() async {
        let event = DayEvent(id: "1", title: "Plan", start: .now, end: .now.addingTimeInterval(60), color: RGB(hex: 0x3366CC), link: URL(string: "https://meet.google.com/abc"))
        let store = store(day: OneMeeting(event: event, allowed: .notAsked))
        await store.lookForMeeting(at: .now)
        #expect(store.current == nil)
    }
}
