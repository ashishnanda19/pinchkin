#if DEBUG
import AppKit
import Core
import Tools

extension NotchCoordinator {
    private func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    /// Puts the pointer somewhere, from the top left of the open tab. No event reports it, so this is the panel looking by itself.
    private func move(_ target: NotchPanelController, to place: CGPoint) {
        let area = NotchLayout.filesRect(target.anchor)
        target.simulatedPointer = CGPoint(x: area.minX + place.x, y: area.maxY - place.y)
    }

    /// The open panel as on the first day: no music, no calendar, no files, no tool set up. Then the light that follows the pointer.
    public func runFirstProbe(write: @escaping (String) -> Void) async {
        func check(_ name: String, _ ok: Bool) { write("\(ok ? "PASS" : "FAIL") \(name)\(ok ? "" : " (pointed \(ToolBox.probePointed?.rawValue ?? "none"), state \(panels.values.map(\.controller.state.rawValue)))")") }
        func shot(_ name: String) async {
            write("SHOT first \(name)")
            await pause(0.6)
        }
        await pause(1)
        guard let target = panels.values.first(where: { $0.anchor.kind == .notch }) ?? panels.values.first else { return write("FAIL no panel") }
        tools.probeBeNew()
        target.simulatedPointer = CGPoint(x: target.anchor.closed.midX, y: target.anchor.closed.midY)
        target.refreshPointer()
        await pause(1.4)
        for (tab, name) in [(NotchTab.music, "music"), (.today, "calendar"), (.files, "files"), (.tools, "tools")] {
            show(tab)
            await pause(1)
            await shot(name)
        }
        func middle(_ tool: Tool) -> CGPoint { CGPoint(x: BenchLayout.rect(of: tool).midX, y: BenchLayout.rect(of: tool).midY) }
        for tool in Tool.allCases where tool != .apps {
            move(target, to: middle(tool))
            await pause(0.25)
            check("the light is on \(tool.rawValue)", ToolBox.probePointed == tool)
            if tool == .weather || tool == .markets { await shot("pointed \(tool.rawValue)") }
        }
        move(target, to: middle(.weather))
        await pause(0.3)
        check("and back on weather", ToolBox.probePointed == .weather)
        move(target, to: CGPoint(x: 400, y: -20))
        await pause(0.4)
        check("it goes off when the pointer has left", ToolBox.probePointed == nil)
        await shot("left")
        for tool in [Tool.weather, .markets, .converter, .agents, .prompter, .claude, .limits, .sound] {
            tools.perform(.show(tool))
            await pause(1)
            await shot("page \(tool.rawValue)")
            tools.perform(.show(nil))
            await pause(0.5)
        }
        // The light once stopped after a while. In, out and away again, also faster than the movement takes.
        func lights(_ tool: Tool, after what: String) async {
            move(target, to: middle(tool))
            await pause(0.15)
            check("after \(what) the light is on \(tool.rawValue)", ToolBox.probePointed == tool)
        }
        for (wait, name) in [(0.03, "a very short visit"), (0.2, "half a movement"), (0.8, "a visit")] {
            move(target, to: middle(.weather))
            tools.perform(.show(.weather))
            await pause(wait)
            tools.perform(.show(nil))
            await pause(0.1)
            await lights(.copies, after: name)
            await pause(0.7)
            await lights(.calls, after: "\(name) and a rest")
        }
        for (wait, name) in [(0.05, "another tab for a moment"), (0.8, "another tab")] {
            // Whoever changes the tab has the pointer on it. Left where a tool was, it can lie below the lower music tab, and the panel closes.
            move(target, to: CGPoint(x: 200, y: -20))
            show(.music)
            await pause(wait)
            show(.tools)
            await pause(0.6)
            await lights(.system, after: name)
            await lights(.claude, after: name)
        }
        // Whoever types in a chat and then goes to another tab gets the keyboard back, and the panel closes when the pointer leaves.
        tools.perform(.show(.claude))
        await pause(0.8)
        target.setTyping(true)
        await pause(0.2)
        check("a chat can have the keyboard", target.panel.isKeyWindow && target.panel.takesKeys)
        show(.music)
        await pause(0.2)
        check("another tab gives it back", !target.panel.isKeyWindow && !target.panel.takesKeys && target.controller.state == .expanded)
        move(target, to: middle(.claude))
        target.refreshPointer()
        await pause(0.8)
        check("and the panel closes when the pointer leaves", target.controller.state != .expanded)
        show(.tools)
        tools.perform(.show(nil))
        for round in 1...6 {
            target.simulatedPointer = CGPoint(x: -1000, y: -1000)
            target.refreshPointer()
            await pause(round.isMultiple(of: 2) ? 1.2 : 0.55)
            target.simulatedPointer = CGPoint(x: target.anchor.closed.midX, y: target.anchor.closed.midY)
            target.refreshPointer()
            await pause(1)
            await lights(round.isMultiple(of: 2) ? .prompter : .converter, after: "closing it, round \(round),")
        }
        dispatcher.send(.openNotch)
        await pause(0.8)
        target.panel.onEscape?()
        await pause(1)
        target.simulatedPointer = CGPoint(x: target.anchor.closed.midX, y: target.anchor.closed.midY)
        target.refreshPointer()
        await pause(1.2)
        await lights(.chatgpt, after: "having had the keyboard")
        // The bench has about a dozen parts. Hundreds would mean that closed ones are kept.
        write("INFO \(target.pointer.count) parts watch the pointer")
        check("parts that are gone are forgotten", target.pointer.count < 60)
        target.simulatedPointer = nil
        target.refreshPointer()
        write("DONE")
    }

    /// Notifications below the closed notch, and questions of agents while the panel is already in use.
    public func runNoticeProbe(write: @escaping (String) -> Void) async {
        func check(_ name: String, _ ok: Bool) { write("\(ok ? "PASS" : "FAIL") \(name)\(ok ? "" : " (notice \(tools.probeNotice ?? "none"), state \(panels.values.map(\.controller.state.rawValue)), tab \(tabs.selected), tool \(tools.open?.rawValue ?? "none"))")") }
        func shot(_ name: String) async {
            write("SHOT notice \(name)")
            await pause(0.6)
        }
        await pause(1)
        guard let target = panels.values.first(where: { $0.anchor.kind == .notch }) ?? panels.values.first else { return write("FAIL no panel") }
        let panel = target.panel, anchor = target.anchor, away = CGPoint(x: -1000, y: -1000)
        func click(_ place: CGPoint) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(with: type, location: CGPoint(x: place.x - panel.frame.minX, y: place.y - panel.frame.minY), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                     windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
                panel.sendEvent(event)
            }
        }
        func rest(at place: CGPoint) {
            target.simulatedPointer = place
            target.refreshPointer()
        }
        /// From the lower left corner of the notice.
        func inNotice(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            let rect = target.tracking.activeRect.offsetBy(dx: panel.frame.minX, dy: panel.frame.minY)
            return CGPoint(x: rect.minX + x, y: rect.minY + y)
        }
        rest(at: away)
        let frontmost = NSWorkspace.shared.frontmostApplication

        // A window of our own, built like the one of Notification Center and read through the real interface.
        let sample = BannerWindow.make()
        sample.orderFrontRegardless()
        await pause(0.3)
        let read = ToolBox.probeReadOwnBanner()
        check("a banner is read through the Accessibility interface", read == "Messages|Ana|Lunch at one?|Reply")
        write("INFO read \(read ?? "nothing")")
        sample.orderOut(nil)

        await tools.probeBanner("Messages", "Ana", "Too early")
        await pause(0.3)
        check("nothing comes before the user switches it on", tools.probeNotice == nil)
        dispatcher.send(.tool(.notice(.turnOn(true))))
        await pause(0.3)
        check("switching it on asks macOS once", ToolBox.probeOpened.count { $0 == "Accessibility" } == 1 && !tools.notices.isAllowed)
        tools.probeAllowNotices()
        await pause(2.4)
        check("the permission is noticed by itself", tools.notices.isAllowed)

        let first = await tools.probeBanner("Messages", "Ana", "Are we still on for lunch at one? I can book the small place around the corner if you like it")
        await pause(0.9)
        check("a message shows below the notch", target.controller.state == .notice && tools.probeNotice == "Ana" && !panel.isKeyWindow && NSWorkspace.shared.frontmostApplication == frontmost)
        await shot("message")
        rest(at: inNotice(150, 40))
        await pause(0.4)
        await tools.probeEndBanner(first)
        await pause(0.6)
        check("it stays under the pointer, and the panel does not open", target.controller.state == .notice)
        click(inNotice(150, 40))
        await pause(0.7)
        let acts = await tools.probeActs()
        check("a click opens it where it came from", acts == ["press"] && tools.probeNotice == nil && target.controller.state == .peek)
        rest(at: away)

        let call = await tools.probeBanner("FaceTime", "Ana", "FaceTime Video", isAlert: true, actions: ["Accept", "Decline"])
        await pause(0.8)
        await shot("call")
        let later = await tools.probeBanner("Reminders", "Water the plants", "")
        await pause(0.8)
        check("a newer one lies on top", tools.probeNotice == "Water the plants")
        await shot("reminder")
        await tools.probeEndBanner(later)
        await pause(0.6)
        check("then the call is there again", tools.probeNotice == "Ana" && target.controller.state == .notice)
        click(inNotice(100, 26))
        await pause(0.5)
        let pressed = await tools.probeActs()
        check("its first button is pressed in macOS", pressed.last == "Name:Accept" && tools.probeNotice == nil)
        await tools.probeEndBanner(call)

        let gone = await tools.probeBanner("Mail", "Invoice 12", "Attached")
        await pause(0.5)
        await tools.probeEndBanner(gone)
        await pause(0.7)
        check("it goes when the banner of macOS goes", target.controller.state == .peek)
        dispatcher.send(.tool(.notice(.turnOn(false))))

        // Questions while the panel is open.
        func ask() -> Process? {
            let helper = Process(), input = Pipe()
            (helper.executableURL, helper.arguments, helper.standardInput, helper.standardOutput) = (Bundle.main.executableURL, ["--agent-hook", "claude"], input, Pipe())
            helper.environment = ["NOTCH_AGENT_SOCKET": ToolBox.probeSocket.path(percentEncoded: false)]
            do { try helper.run() } catch { return nil }
            try? input.fileHandleForWriting.write(contentsOf: Data(#"{"hook_event_name":"PermissionRequest","session_id":"1","cwd":"/Users/me/website","tool_name":"Bash","tool_input":{"command":"swift test"}}"#.utf8))
            try? input.fileHandleForWriting.close()
            return helper
        }
        func settle(_ helper: Process?) async {
            helper?.terminate()
            for _ in 0..<100 where tools.agents.waiting > 0 { await pause(0.02) }
            await pause(0.6)
        }
        for (tab, tool) in [(NotchTab.music, Tool?.none), (.today, nil), (.tools, nil), (.tools, .markets)] {
            rest(at: CGPoint(x: anchor.closed.midX, y: anchor.closed.midY))
            show(tab)
            if tab == .tools { tools.perform(.show(tool)) }
            await pause(1)
            if tab == .today { await shot("calendar") }
            let wasOpen = target.controller.state == .expanded, helper = ask()
            for _ in 0..<150 where tools.agents.waiting == 0 { await pause(0.02) }
            await pause(0.5)
            if tab == .today { await shot("question") }
            let name = tool?.rawValue ?? "\(tab)"
            check("an open panel turns from \(name) to the question by itself", wasOpen && tabs.selected == .tools && tools.open == .agents)
            await settle(helper)
            check("and back to \(name) after it", target.controller.state == .expanded && tabs.selected == tab && (tab != .tools || tools.open == tool))
        }
        // The same again after the first question was left alone.
        tools.perform(.show(nil))
        let one = ask()
        for _ in 0..<150 where tools.agents.waiting == 0 { await pause(0.02) }
        await pause(0.5)
        dispatcher.send(.tool(.show(nil)))
        rest(at: away)
        await pause(1.2)
        check("a question that was left waits at the closed notch", target.controller.state == .peek && tools.agents.waiting == 1)
        let two = ask()
        for _ in 0..<150 where tools.agents.waiting == 1 { await pause(0.02) }
        await pause(0.6)
        check("the next question opens the notch again", target.controller.state == .expanded && tools.open == .agents && tools.agents.waiting == 2)
        one?.terminate()
        await settle(two)
        // The prompter is not interrupted.
        rest(at: CGPoint(x: anchor.closed.midX, y: anchor.closed.midY))
        await pause(0.8)
        show(.tools)
        tools.perform(.show(.prompter))
        await pause(0.8)
        tools.perform(.prompter(.play))
        await pause(0.5)
        let three = ask()
        for _ in 0..<150 where tools.agents.waiting == 0 { await pause(0.02) }
        await pause(0.8)
        check("someone who reads from the prompter is not interrupted", tools.open == .prompter && tools.agents.waiting == 1)
        tools.perform(.prompter(.pause))
        await pause(0.8)
        check("the question comes as soon as they stop", tools.open == .agents)
        await settle(three)
        target.simulatedPointer = nil
        target.refreshPointer()
        write("DONE")
    }
}

/// With the roles and names that Notification Center uses.
private final class BannerWindow: NSView {
    static func make() -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: -3000, y: 100, width: 300, height: 70), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let banner = BannerWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 70))
        for (place, line) in [("date", "now"), ("title", "Ana"), ("body", "Lunch at one?")].enumerated() {
            let text = NSTextField(labelWithString: line.1)
            text.setAccessibilityIdentifier(line.0)
            text.frame = CGRect(x: 10, y: 48 - 20 * place, width: 280, height: 18)
            banner.addSubview(text)
        }
        window.contentView = NSView(frame: banner.frame)
        window.contentView?.addSubview(banner)
        return window
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilitySubrole() -> NSAccessibility.Subrole? { NSAccessibility.Subrole(rawValue: "AXNotificationCenterBanner") }
    override func accessibilityLabel() -> String? { "Messages, Ana, Lunch at one?" }
    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? { ["Reply", "Close"].map { NSAccessibilityCustomAction(name: $0) { true } } }
}
#endif
