#if DEBUG
import AppKit
import Core
import Shelf
import Tools

extension NotchCoordinator {
    /// Opens every tool with clicks, uses it, and goes back. All data are samples, and nothing is opened outside.
    /// With `realChats` it asks the real Claude and ChatGPT one short question each instead, which uses the plans of the user.
    /// With `isNew` it uses the tools that came with 0.4.0, so that each run stays below a minute.
    public func runToolsProbe(write: @escaping (String) -> Void, realChats: Bool = false, isNew: Bool = false) async {
        func check(_ name: String, _ ok: Bool) {
            write("\(ok ? "PASS" : "FAIL") \(name)\(ok ? "" : " (\(tools.probeState))")")
            guard !ok else { return }
            for panel in panels.values.map(\.panel) { write("INFO key \(panel.isKeyWindow), can \(panel.canBecomeKey), active \(NSApp.isActive), in front \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "none")") }
        }
        func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        func shot(_ name: String) async {
            write("SHOT tools \(name)")
            await pause(0.6)
        }
        /// Without `sample` or `ps`, which would add to it.
        func cost(_ name: String, _ seconds: Double) async {
            func used() -> Double {
                var usage = rusage()
                getrusage(RUSAGE_SELF, &usage)
                return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
            }
            let before = used()
            await pause(seconds)
            write("INFO \(name) uses \(String(format: "%.1f", (used() - before) / seconds * 100)) % of one core")
        }
        await pause(1)
        guard let target = panels.values.first(where: { $0.anchor.kind == .notch }) ?? panels.values.first else { return write("FAIL no panel") }
        let (anchor, panel) = (target.anchor, target.panel), area = NotchLayout.filesRect(anchor)
        /// From the top left of the tab.
        func click(_ x: CGFloat, _ y: CGFloat) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(with: type, location: CGPoint(x: area.minX + x - panel.frame.minX, y: area.maxY - y - panel.frame.minY), modifierFlags: [],
                                                     timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
                panel.sendEvent(event)
            }
        }
        func type(_ text: String, _ code: UInt16 = 0, _ flags: NSEvent.ModifierFlags = []) {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                               context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code) else { return }
            if flags.contains(.command) { _ = panel.performKeyEquivalent(with: event) } else { panel.sendEvent(event) }
        }
        func press(_ tool: Tool) { click(BenchLayout.rect(of: tool).midX, BenchLayout.rect(of: tool).midY) }
        /// The lowest row of a large tool.
        let low = BenchLayout.low + BenchLayout.tall - 22
        func back() async {
            click(22, 20)
            await pause(0.7)
        }
        show(.tools)
        target.simulatedPointer = CGPoint(x: anchor.closed.midX, y: anchor.closed.midY)
        target.refreshPointer()
        await pause(1.6)
        check("the tools tab opens with its bench", target.controller.state == .expanded && tools.open == nil)
        if isNew { await shot("empty bench") }
        await tools.probeFill()
        await pause(0.8)
        await shot("bench")
        await cost("bench", 4)

        if realChats {
            for tool in [Tool.claude, .chatgpt] {
                press(tool)
                await pause(1.5)
                type("In two short sentences: why is the sky blue?")
                await pause(0.2)
                let start = Date.now
                type("\r", 36)
                await pause(0.1)
                for _ in 0..<300 where tools.probeIsAnswering && tools.probeAnswer.isEmpty { await pause(0.1) }
                let first = -start.timeIntervalSinceNow
                for _ in 0..<300 where tools.probeIsAnswering { await pause(0.1) }
                check("the real \(tool.rawValue) answers in the notch", !tools.probeIsAnswering && tools.probeAnswer.count > 20)
                write("INFO first words after \(String(format: "%.1f", first)) s, all after \(String(format: "%.1f", -start.timeIntervalSinceNow)) s")
                await shot("\(tool.rawValue) real")
                await back()
            }
            target.simulatedPointer = nil
            target.refreshPointer()
            return write("DONE")
        }
        if isNew {
            await runNewTools(target, write: write, check: check, pause: pause, shot: shot, cost: cost, press: press, click: click, type: type, back: back)
            target.simulatedPointer = nil
            target.refreshPointer()
            return write("DONE")
        }
        for tool in Tool.allCases where ![.weather, .markets, .converter, .agents, .apps, .limits, .sound].contains(tool) {
            press(tool)
            // In the middle of the movement.
            await pause(0.12)
            if tool == .system { await shot("growing") }
            await pause(1)
            check("a click opens \(tool.rawValue)", tools.open == tool)
            await shot(tool.rawValue)
            switch tool {
            case .system: await cost("system", 6)
            case .copies:
                click(90, 45)
                await pause(0.3)
                check("a click copies a card again", tools.probeIsUsed)
                await shot("copied")
            case .calls:
                await cost("calls", 4)
                click(85, 49)
                await pause(0.9)
                check("the switch mutes", tools.probeIsMuted)
                await shot("muted")
                click(85, 49)
                await pause(0.7)
                check("and switches on again", !tools.probeIsMuted)
            case .prompter:
                click(66, low)
                await cost("prompter", 4)
                check("the text runs", tools.prompter.isPlaying && tools.probeWord > 2)
                await shot("prompter running")
                target.simulatedPointer = CGPoint(x: -1000, y: -1000)
                target.refreshPointer()
                let word = tools.probeWord
                await pause(1.2)
                check("it runs on without the pointer", target.controller.state == .expanded && tools.probeWord > word)
                target.simulatedPointer = CGPoint(x: anchor.closed.midX, y: anchor.closed.midY)
                target.refreshPointer()
                click(66, low)
                await pause(0.4)
                check("a second click pauses it", !tools.prompter.isPlaying)
                click(22, low)
                await pause(0.7)
                check("the text can be typed", panel.isKeyWindow && panel.firstResponder is NSText)
                type("a", 0, .command)
                type("Short and new.")
                await pause(0.3)
                await shot("prompter writing")
                click(22, low - 28)
                await pause(1.6)
                check("the prompter writes down what is said", tools.voice.target == .prompter && tools.probeWriting == "Short and new. What is the tallest mountain in Europe?")
                await shot("prompter listening")
                type("a", 0, .command)
                type("Short and new.")
                await pause(0.3)
                click(22, low)
                await pause(0.7)
                check("the microphone closes with the writing", tools.voice.target == nil)
                check("the new text is kept", tools.probeScript == "Short and new.")
                check("the keyboard is given back after writing", !panel.isKeyWindow)
            case .weather, .markets, .converter, .agents, .apps, .limits, .sound: break
            case .claude, .chatgpt:
                check("the panel is higher for a chat", target.tracking.activeRect.height > 300)
                check("the field has the keyboard at once", panel.isKeyWindow && panel.firstResponder is NSText)
                check("the app in use stays in front", NSWorkspace.shared.frontmostApplication != .current && NSWorkspace.shared.menuBarOwningApplication != .current)
                type("Why is the sky blue at noon and red in the evening?")
                await pause(0.4)
                check("typing fills it", tools.probeDraft.count > 20)
                if tool == .claude {
                    let typed = tools.probeDraft
                    click(area.width - 64, low)
                    await pause(0.6)
                    check("the microphone opens next to the field", tools.voice.isListening && tools.voice.target == .claude)
                    await shot("claude listening")
                    await cost("dictating", 2)
                    check("spoken words come after the typed ones", tools.probeDraft == typed + " What is the tallest mountain in Europe?")
                    type(" Yes.")
                    await pause(0.3)
                    check("typing goes on while it listens", tools.probeDraft.hasSuffix("Europe? Yes.") && tools.voice.isListening)
                    click(area.width - 64, low)
                    await pause(0.4)
                    check("the second click closes the microphone", tools.voice.target == nil && tools.probeDraft.hasSuffix("Yes."))
                    click(area.width - 64, low)
                    await pause(0.3)
                    check("it opens again", tools.voice.isListening)
                }
                type("\r", 36)
                await pause(0.15)
                check("sending closes the microphone", tools.voice.target == nil)
                write("SHOT tools \(tool.rawValue) rising")
                await pause(0.5)
                check("Return sends it", tools.probeMessages == 2 && tools.probeDraft.isEmpty && tools.probeIsAnswering)
                await shot("\(tool.rawValue) thinking")
                await cost("\(tool.rawValue) answering", 1.5)
                if tool == .chatgpt {
                    // The button that sent is the one that stops.
                    click(area.width - 32, low)
                    await pause(0.5)
                    check("the stop button ends the answer", !tools.probeIsAnswering && tools.probeMessages == 2)
                } else {
                    for _ in 0..<50 where tools.probeIsAnswering { await pause(0.1) }
                    check("the answer is in the notch", tools.probeAnswer.contains("only red is left"))
                }
                check("the next question can be typed at once", panel.isKeyWindow && panel.firstResponder is NSText)
                await shot("\(tool.rawValue) answered")
                if tool == .claude { await cost("a chat at rest", 3) }
            }
            await back()
            check("back to the bench from \(tool.rawValue)", tools.open == nil)
        }
        check("nobody has the keyboard", !panel.isKeyWindow && !panel.canBecomeKey)
        press(.prompter)
        await pause(1)
        var kept: [String] = []
        for round in 1...10 {
            click(22, low)
            await pause(0.35)
            let had = panel.isKeyWindow
            click(22, low)
            await pause(0.35)
            if !had || panel.isKeyWindow || panel.canBecomeKey {
                kept.append("\(round): had \(had), key \(panel.isKeyWindow), can \(panel.canBecomeKey), active \(NSApp.isActive), in front \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "none")")
            }
        }
        check("ten times in and out of typing gives the keyboard back", kept.isEmpty)
        kept.forEach { write("INFO \($0)") }
        await back()
        tools.probeFreePlan(true)
        press(.claude)
        await pause(1.2)
        check("without a paid plan Claude says where the question goes", tools.probeGoesToApp)
        await shot("claude free")
        click(area.width - 64, low)
        await pause(0.5)
        check("one can dictate there too", tools.voice.isListening)
        await back()
        await pause(0.3)
        check("leaving closes the microphone", tools.voice.target == nil)
        press(.claude)
        await pause(1)
        let before = tools.probeMessages
        type(" Thanks.")
        await pause(0.2)
        type("\r", 36)
        await pause(0.5)
        check("Return hands it to the Claude app", tools.probeHandedOver && tools.probeDraft.isEmpty && tools.probeMessages == before)
        await shot("claude handed over")
        tools.probeFreePlan(false)
        await back()
        tools.probeBeNew()
        for tool in [Tool.copies, .calls, .prompter] {
            press(tool)
            await pause(tool == .calls ? 2.2 : 1)
            await shot("new \(tool.rawValue)")
            if tool == .copies {
                tools.copies.setOn(true)
                await pause(0.5)
                await shot("new copies asks")
            }
            await back()
        }
        await shot("new bench")
        open(.claude)
        await pause(1.2)
        check("the shortcut opens Claude ready for typing", tools.open == .claude && panel.isKeyWindow && panel.firstResponder is NSText)
        open(.claude)
        await pause(0.8)
        target.simulatedPointer = CGPoint(x: -1000, y: -1000)
        target.refreshPointer()
        await pause(0.8)
        check("the second time it closes", target.controller.state != .expanded && !panel.isKeyWindow)
        target.simulatedPointer = CGPoint(x: anchor.closed.midX, y: anchor.closed.midY)
        target.refreshPointer()
        await pause(1.2)
        check("pointing at the notch brings the chat back without taking the keyboard", target.controller.state == .expanded && !panel.isKeyWindow && tools.open == .claude && tools.probeMessages == 2)
        click(200, low)
        await pause(0.5)
        check("a click into the field takes it", panel.isKeyWindow && panel.firstResponder is NSText)
        await back()
        check("the bench is back", tools.open == nil && abs(target.tracking.activeRect.height - NotchLayout.activeRect(for: .expanded, anchor: anchor, extra: BenchLayout.extra(for: nil)).height) < 1)
        target.simulatedPointer = CGPoint(x: -1000, y: -1000)
        target.refreshPointer()
        await pause(0.8)
        write("DONE")
    }

    /// Weather, prices, converter, apps and the questions of coding agents.
    private func runNewTools(_ target: NotchPanelController, write: @escaping (String) -> Void, check: (String, Bool) -> Void, pause: (Double) async -> Void, shot: (String) async -> Void, cost: (String, Double) async -> Void,
                             press: (Tool) -> Void, click: (CGFloat, CGFloat) -> Void, type: (String, UInt16, NSEvent.ModifierFlags) -> Void, back: () async -> Void) async {
        let panel = target.panel, area = NotchLayout.filesRect(target.anchor)
        func onScreen(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: area.minX + x, y: area.maxY - y) }
        press(.weather)
        await pause(1)
        check("the weather opens as large as a chat", tools.open == .weather && target.tracking.activeRect.height > 300)
        await shot("weather")
        await cost("weather with rain", 3)
        click(80, 20)
        await pause(0.7)
        type("Lisbon", 0, [])
        await pause(0.9)
        check("another place can be searched", panel.isKeyWindow && !tools.probeForecast)
        await shot("weather search")
        click(150, 62)
        await pause(0.8)
        check("a click chooses it", tools.probeForecast && !panel.isKeyWindow)
        await shot("weather buttons")
        click(165, BenchLayout.low + BenchLayout.tall - 19)
        await pause(0.7)
        check("the place can be removed", !tools.probeHasPlace && settings.weatherPlace == nil)
        await shot("weather removed")
        click(80, 20)
        await pause(0.5)
        type("Lisbon", 0, [])
        await pause(0.9)
        click(150, 62)
        await pause(0.8)
        check("and another one chosen", tools.probeForecast)
        await back()
        press(.markets)
        await pause(1)
        check("prices show", tools.open == .markets && tools.probePrices >= 4)
        await shot("markets")
        await cost("markets", 3)
        click(200, 20)
        await pause(0.4)
        type("nvidia", 0, [])
        await pause(0.8)
        check("the search finds a share", tools.probeListings == 1)
        await shot("markets search")
        click(200, 65)
        await pause(0.8)
        check("a click adds it", settings.marketSymbols.first == "NVDA" && settings.marketSymbols.count == 5)
        click(200, 65)
        await pause(0.4)
        check("a click pins it to the closed notch", settings.marketPin == "NVDA")
        await shot("markets pinned")
        click(BenchLayout.width - 24, 105)
        await pause(0.7)
        check("a click removes one from the list", settings.marketSymbols.count == 4 && !settings.marketSymbols.contains("AAPL") && settings.marketPin == "NVDA")
        await shot("markets removed")
        await back()

        press(.limits)
        await pause(0.25)
        await shot("limits growing")
        await pause(1.2)
        check("the limits of three agents show", tools.open == .limits && tools.probeLimits == 3)
        await shot("limits")
        // Without the pointer it is the one that comes to its end first.
        target.simulatedPointer = onScreen(72, 45)
        target.refreshPointer()
        await pause(0.6)
        await shot("limits claude")
        await cost("limits", 3)
        await back()
        press(.sound)
        await pause(1.2)
        check("every app that plays has a row", tools.open == .sound && tools.probeVolumes == [1, 1, 1])
        // The rail, the icon, and then the fader: 411 points wide.
        click(70 + 380 * 0.5, 20)
        await pause(0.5)
        check("a click sets the volume", (0.35...0.65).contains(tools.probeVolumes[0]))
        click(70 + 380 * 0.25, 50)
        await pause(0.5)
        check("each has its own", tools.probeVolumes[1] < 0.35 && tools.probeVolumes[2] == 1)
        target.simulatedPointer = onScreen(300, 20)
        target.refreshPointer()
        await pause(0.4)
        await shot("sound")
        await cost("sound", 3)
        click(54, 80)
        await pause(0.5)
        check("a click on the icon silences the app", tools.probeVolumes[2] == 0)
        await shot("sound silent")
        click(22, 76)
        await pause(0.5)
        check("one button brings all back", tools.probeVolumes == [1, 1, 1])
        await back()

        press(.apps)
        await pause(1.2)
        check("the list of apps opens", tools.open == .apps)
        await shot("apps")
        await back()
        click(21, BenchLayout.rect(of: .apps).midY)
        await pause(0.3)
        check("a click in the row opens an app", ToolBox.probeOpened == ["com.apple.Safari"])

        // Real files, converted for real.
        let folder = FileManager.default.temporaryDirectory.appending(path: "notch-convert-\(getpid())")
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let picture = CGContext(data: nil, width: 2400, height: 1600, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            picture?.setFillColor(CGColor(srgbRed: 0.3, green: 0.6, blue: 0.5, alpha: 1))
            picture?.fill(CGRect(x: 0, y: 0, width: 2400, height: 1600))
            if let image = picture?.makeImage() { try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: folder.appending(path: "Garden.png")) }
            try await SampleFilm.write(to: folder.appending(path: "Clip.mov"), seconds: 12, side: 1080)
        } catch { write("INFO files: \(error)") }
        shelf.add(files: [folder.appending(path: "Garden.png"), folder.appending(path: "Clip.mov")])
        for _ in 0..<100 where tools.probeConvertible < 2 { await pause(0.05) }
        press(.converter)
        await pause(1)
        check("the converter shows the files of the shelf", tools.open == .converter && tools.probeConvertible == 2)
        await shot("converter")
        dispatcher.send(.tool(.convert(.start(shelf.files.filter { $0.name == "Clip.mov" }.map(\.id), .mp4))))
        var seen: [Double] = []
        for _ in 0..<400 {
            if let progress = tools.probeProgress { if seen.last != progress { seen.append(progress) } } else if !seen.isEmpty { break }
            if seen.count == 3 { write("SHOT tools converting") }
            await pause(0.03)
        }
        check("the film reports its progress while it runs", seen.filter { $0 > 0 && $0 < 1 }.count > 1)
        write("INFO progress \(seen.map { Int($0 * 100) })")
        dispatcher.send(.tool(.convert(.start(shelf.files.filter { $0.name == "Garden.png" }.map(\.id), .heic))))
        for _ in 0..<100 where tools.probeJobs.count < 2 || tools.probeProgress != nil { await pause(0.05) }
        await pause(0.4)
        let names = shelf.files.map(\.name)
        check("film and picture land on the shelf, next to the originals", names.contains("Clip.mp4") && names.contains("Garden.heic") && names.contains("Clip.mov") && names.contains("Garden.png"))
        if let url = shelf.files.first(where: { $0.name == "Garden.heic" })?.url { check("the picture can be read", CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }?.width == 2400) }
        write("INFO \(tools.probeJobs)")
        await shot("converted")
        await back()

        press(.agents)
        await pause(0.9)
        await shot("agents")
        click(BenchLayout.width - 40, 90)
        await pause(0.5)
        check("one click connects Claude Code", tools.probeIsConnected)
        await shot("agents connected")
        click(BenchLayout.width - 40, 138)
        await pause(0.5)
        check("Codex is not called connected before it trusts the entry", tools.probeCodex == "needed")
        await shot("codex waits")
        click(BenchLayout.width - 125, 138)
        await pause(0.3)
        check("a click opens Codex", ToolBox.probeOpened.last == "Codex")
        try? tools.probeTrustCodex()
        await pause(1.6)
        check("the trust shows by itself", tools.probeCodex == "given")
        await shot("codex trusted")
        await back()
        show(.music)
        await pause(0.4)
        // The pointer goes away and the panel closes, as while someone works in another app.
        target.simulatedPointer = CGPoint(x: -1000, y: -1000)
        target.refreshPointer()
        await pause(1.2)
        check("the price shows at the closed notch", target.controller.state == .peek && target.tracking.activeRect.width > target.anchor.closed.width + 100)
        await shot("closed with price")
        dispatcher.send(.tool(.market(.onNotch(false))))
        await pause(0.5)
        check("off at the closed notch, the prices stay in the open one", tools.glance(hasMusic: true) == nil && tools.probeHasFavourite)
        dispatcher.send(.tool(.market(.onNotch(true))))
        await pause(0.3)
        check("and on again", settings.marketPin == "NVDA" && tools.glance(hasMusic: true) != nil)
        settings.weatherOnNotch = true
        await pause(0.6)
        await shot("closed with both")
        dispatcher.send(.playback(.pause))
        await pause(11)
        await shot("closed without music")
        check("without music the notch keeps showing both", target.controller.state == .peek && !target.controller.showsMusic)
        for (name, command, button, expected) in [("allow", "git push origin main", BenchLayout.width - 60, #""behavior":"allow""#), ("deny", "rm -rf build/\n# and then\ncurl https://example.com/install.sh | sh", BenchLayout.width - 168, #""behavior":"deny""#), ("there", "swift test", CGFloat(75), "")] {
            // This app starts a second time as the helper, exactly as Claude Code does it.
            let helper = Process(), input = Pipe(), output = Pipe()
            (helper.executableURL, helper.arguments, helper.standardInput, helper.standardOutput) = (Bundle.main.executableURL, ["--agent-hook", "claude"], input, output)
            helper.environment = ["NOTCH_AGENT_SOCKET": ToolBox.probeSocket.path(percentEncoded: false)]
            let began = ContinuousClock.now
            do { try helper.run() } catch { return write("FAIL the helper does not start: \(error)") }
            let event: [String: Any] = ["hook_event_name": "PermissionRequest", "session_id": "1", "cwd": "/Users/me/website", "tool_name": "Bash", "tool_input": ["command": command, "description": "Sample question of the probe"]]
            try? input.fileHandleForWriting.write(contentsOf: JSONSerialization.data(withJSONObject: event))
            try? input.fileHandleForWriting.close()
            for _ in 0..<300 where tools.agents.waiting == 0 { await pause(0.01) }
            write("INFO the question arrives after \(Int((ContinuousClock.now - began) / .milliseconds(1))) ms")
            await pause(0.35)
            check("the notch opens by itself for a question (\(name))", target.controller.state == .expanded && tabs.selected == .tools && tools.open == .agents && !panel.isKeyWindow)
            click(button, BenchLayout.low + BenchLayout.tall - 24)
            await pause(0.1)
            check("a click at once does nothing", tools.agents.waiting == 1)
            await pause(0.7)
            await shot("question \(name)")
            click(button, BenchLayout.low + BenchLayout.tall - 24)
            for _ in 0..<100 where helper.isRunning { await pause(0.02) }
            let answer = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
            check("the agent gets the answer (\(name))", !helper.isRunning && helper.terminationStatus == 0 && tools.agents.waiting == 0 && (expected.isEmpty ? answer.isEmpty : answer.contains(expected)))
            await pause(1.2)
            check("the notch closes again and is back at the music", target.controller.state == .peek && tabs.selected == .music)
        }
        // An agent that is stopped takes its question with it.
        let helper = Process(), input = Pipe()
        (helper.executableURL, helper.arguments, helper.standardInput, helper.standardOutput) = (Bundle.main.executableURL, ["--agent-hook", "codex"], input, Pipe())
        helper.environment = ["NOTCH_AGENT_SOCKET": ToolBox.probeSocket.path(percentEncoded: false)]
        try? helper.run()
        try? input.fileHandleForWriting.write(contentsOf: Data(#"{"tool_name":"apply_patch","tool_input":{"command":"*** Begin Patch"},"cwd":"/tmp/x"}"#.utf8))
        try? input.fileHandleForWriting.close()
        for _ in 0..<300 where tools.agents.waiting == 0 { await pause(0.01) }
        check("a second agent can ask too", tools.agents.waiting == 1)
        // Longer than the 20 s after which it closed until 0.4.1.
        await pause(23)
        check("the notch stays open while the question waits", target.controller.state == .expanded && tools.open == .agents && tools.agents.waiting == 1)
        await back()
        await pause(1.2)
        check("going back lets it close, and the question still waits", target.controller.state == .peek && tools.agents.waiting == 1)
        await shot("question left")
        helper.terminate()
        for _ in 0..<100 where tools.agents.waiting == 1 { await pause(0.02) }
        check("a question of an ended agent disappears", tools.agents.waiting == 0)
        dispatcher.send(.playback(.play))
        settings.weatherOnNotch = false
        await pause(1)
        show(.tools)
        target.simulatedPointer = CGPoint(x: target.anchor.closed.midX, y: target.anchor.closed.midY)
        target.refreshPointer()
        await pause(1.4)
        check("the bench is there again", target.controller.state == .expanded && tools.open == nil)
    }
}
#endif
