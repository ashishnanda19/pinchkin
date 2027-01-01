#if DEBUG
import AppKit
import ApplicationServices
import Core
import Tools
import SwiftUI

/// Reads a window through the accessibility interface of macOS, as VoiceOver does. SwiftUI describes its views only when it is asked this way.
public enum AccessibilityAudit {
    public struct Element: Sendable {
        public let role, label, value: String
        public let isFocused, isSelected: Bool
        public var line: String { "\(role) \"\(label)\"\(value.isEmpty ? "" : " = \(value)")\(isFocused ? " (focused)" : "")\(isSelected ? " (selected)" : "")" }
    }

    private static let controls: Set<String> = [kAXButtonRole, kAXCheckBoxRole, kAXSliderRole, kAXPopUpButtonRole, kAXRadioButtonRole, kAXMenuButtonRole, kAXDisclosureTriangleRole, kAXTextFieldRole,
                                                kAXImageRole, kAXIncrementorRole, "AXLink"]
    /// The buttons that macOS puts into the title bar and into scroll bars have a role description instead of a name.
    private static let systemButtons: Set<String> = [kAXCloseButtonSubrole, kAXMinimizeButtonSubrole, kAXZoomButtonSubrole, kAXFullScreenButtonSubrole,
                                                     kAXIncrementArrowSubrole, kAXDecrementArrowSubrole, kAXIncrementPageSubrole, kAXDecrementPageSubrole]

    /// The window with this title. Inside one process macOS answers on the asking thread, so this has to be the main one.
    @MainActor
    public static func elements(ofWindow title: String) -> [Element] {
        func read(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        }
        func text(_ element: AXUIElement, _ name: String) -> String? { (read(element, name) as? String).flatMap { $0.isEmpty ? nil : $0 } }
        let app = AXUIElementCreateApplication(getpid())
        guard let window = (read(app, kAXWindowsAttribute) as? [AXUIElement])?.first(where: { text($0, kAXTitleAttribute) == title }) else { return [] }
        var found: [Element] = []
        func visit(_ element: AXUIElement, _ depth: Int) {
            guard depth < 50, found.count < 500 else { return }
            let role = text(element, kAXRoleAttribute) ?? "none"
            guard !systemButtons.contains(text(element, kAXSubroleAttribute) ?? "") else { return }
            // A control can be named by the text beside it.
            let title = read(element, kAXTitleUIElementAttribute).map { $0 as! AXUIElement }.flatMap { text($0, kAXValueAttribute) }
            let label = text(element, kAXDescriptionAttribute) ?? text(element, kAXTitleAttribute) ?? title ?? ""
            let value = text(element, kAXValueDescriptionAttribute) ?? read(element, kAXValueAttribute).map { "\($0)" } ?? ""
            if controls.contains(role) || !label.isEmpty || !value.isEmpty {
                found.append(Element(role: role, label: label, value: value, isFocused: read(element, kAXFocusedAttribute) as? Bool ?? false,
                                     isSelected: read(element, kAXSelectedAttribute) as? Bool ?? false))
            }
            for child in read(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] { visit(child, depth + 1) }
        }
        for child in read(window, kAXChildrenAttribute) as? [AXUIElement] ?? [] { visit(child, 0) }
        return found
    }

    /// Controls and pictures that VoiceOver could only call "button" or "image".
    public static func unnamed(in elements: [Element]) -> [Element] { elements.filter { $0.label.isEmpty && controls.contains($0.role) } }
}

extension NotchCoordinator {
    /// Opens the notch from the menu command, uses it with keys, and reads every tab as VoiceOver would.
    public func runAccessProbe(write: @escaping (String) -> Void, isPlaying: () -> Bool, addFiles: () -> Void) async {
        func check(_ name: String, _ ok: Bool) { write("\(ok ? "PASS" : "FAIL") \(name)") }
        func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        await pause(1)
        guard let target = panels.values.first(where: { $0.anchor.kind == .notch }) else { return write("FAIL no notch panel") }
        let panel = target.panel
        func key(_ characters: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                               context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) else { return }
            if flags.contains(.command) { _ = panel.performKeyEquivalent(with: event) } else { panel.sendEvent(event) }
        }
        func read(_ name: String, expecting labels: [String]) {
            let elements = AccessibilityAudit.elements(ofWindow: panel.title), unnamed = AccessibilityAudit.unnamed(in: elements)
            for element in elements { write("READ \(name): \(element.line)") }
            let missing = labels.filter { label in !elements.contains { $0.label.contains(label) || $0.value.contains(label) } }
            check("\(name): every control has a name", unnamed.isEmpty && !elements.isEmpty)
            check("\(name): VoiceOver finds what it needs\(missing.isEmpty ? "" : ", missing \(missing)")", missing.isEmpty)
        }
        // The pointer of the user stays out of this.
        target.simulatedPointer = CGPoint(x: -1000, y: -1000)
        target.refreshPointer()
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        read("closed", expecting: ["Evening Signal"])
        check("closed, it never takes the keyboard", !panel.canBecomeKey)
        // When the user turns to another app, the panel rightly loses the keyboard and closes. This tells it apart from a fault.
        let note: @MainActor (String) -> Void = { write($0) }
        let begin = Date.now, workspace = NSWorkspace.shared.notificationCenter
        var tokens: [(NotificationCenter, any NSObjectProtocol)] = []
        for (center, name, text) in [(NotificationCenter.default, NSWindow.didResignKeyNotification, "a window of ours lost the keyboard"), (workspace, NSWorkspace.activeSpaceDidChangeNotification, "the user went to another Space"),
                                     (workspace, NSWorkspace.didActivateApplicationNotification, "another app came to the front")] {
            tokens.append((center, center.addObserver(forName: name, object: nil, queue: .main) { _ in
                func ago(_ type: CGEventType) -> String { String(format: "%.2f", CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: type)) }
                MainActor.assumeIsolated {
                    note("INFO \(String(format: "%.2f", Date.now.timeIntervalSince(begin))) s: \(text). Seconds since a real click \(ago(.leftMouseDown)), key \(ago(.keyDown)), scroll \(ago(.scrollWheel)), in front \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "none")")
                }
            }))
        }
        defer { tokens.forEach { $0.0.removeObserver($0.1) } }
        openForKeyboard()
        for _ in 0..<6 {
            write("INFO \(target.controller.state.rawValue), key \(panel.isKeyWindow), our key window \(NSApp.keyWindow?.title ?? "none"), in front \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "none")")
            await pause(0.2)
        }
        check("the menu command opens it and it stays open without the pointer", target.controller.state == .expanded)
        check("it has the keyboard", panel.isKeyWindow)
        // Without a click in the menu macOS may refuse this to a probe.
        write("INFO our app is in front: \(NSWorkspace.shared.frontmostApplication == .current)")
        read("music", expecting: ["Evening Signal, The Paper Lanterns", "Position", "Battery", "Previous track", "Pause", "Next track", "Music Stage", "Files and AirDrop", "Calendar"])
        // Without it Tab moves nowhere, so the keys below have to be enough.
        write("INFO keyboard navigation of macOS is \(NSApp.isFullKeyboardAccessEnabled ? "on" : "off")")
        key("\u{F703}", 124)
        await pause(0.4)
        check("the right arrow plays the next song", AccessibilityAudit.elements(ofWindow: panel.title).contains { $0.value.contains("Remarkably Long Song Title") })
        key("\u{F702}", 123)
        await pause(0.4)
        let was = isPlaying()
        key(" ", 49)
        await pause(0.4)
        check("Space plays or pauses", isPlaying() != was)
        key(" ", 49)
        await pause(0.3)
        key("2", 19, .command)
        await pause(0.8)
        check("Command-2 shows the calendar", tabs.selected == .today)
        read("calendar", expecting: ["Next day"])
        key("\u{F703}", 124)
        await pause(0.7)
        check("the right arrow shows the next day", AccessibilityAudit.elements(ofWindow: panel.title).contains { $0.label == "Previous day" })
        key("\u{F702}", 123)
        await pause(0.3)
        addFiles()
        for _ in 0..<100 where shelf.probeNames.count < 3 { await pause(0.02) }
        key("3", 20, .command)
        await pause(1.2)
        check("Command-3 shows the files", tabs.selected == .files)
        read("files", expecting: ["AirDrop"] + shelf.probeNames)
        panel.makeFirstResponder(nil)
        key("\u{F703}", 124)
        await pause(0.2)
        let first = shelf.probeSelection
        key("\u{F703}", 124)
        await pause(0.2)
        check("the arrow keys choose an item", first.count == 1 && shelf.probeSelection.count == 1 && first != shelf.probeSelection)
        let count = shelf.probeNames.count
        key("\u{7F}", 51, .command)
        await pause(0.6)
        check("Command-Delete takes it off the shelf", shelf.probeNames.count == count - 1)
        key("4", 21, .command)
        await pause(1)
        check("Command-4 shows the tools", tabs.selected == .tools && tools.open == nil)
        read("tools", expecting: ["Weather", "Markets", "Converter", "Approvals", "System", "Clipboard", "Calls", "Prompter", "Claude", "ChatGPT", "Quick apps", "AI limits", "App volume"])
        for (number, tool, expected) in [("1", Tool.weather, ["City or town"]), ("2", .markets, ["Show Prices"]), ("3", .converter, ["Choose files", "All tools"]), ("4", .agents, ["Connect Claude Code"]), ("5", .system, ["CPU", "Memory", "Received", "Open Activity Monitor", "All tools"]), ("6", .copies, ["Call the plumber", "Forget all copies"]),
                                         ("7", .calls, ["Microphone for all apps", "Join Design review", "Leave"]), ("8", .prompter, ["Hello and welcome", "Start", "140 words per minute"]), ("9", .claude, ["Ask Claude", "Send", "Explain", "ChatGPT"]), ("0", .chatgpt, ["Ask ChatGPT", "Claude"]), ("a", .apps, ["Search your apps", "Add Calculator"]), ("b", .limits, ["Ask again", "Claude Code: 5 hours 62% left"]), ("c", .sound, ["Volume of Music", "Silence Safari"])] {
            panel.makeFirstResponder(nil)
            key(number, 0)
            await pause(0.9)
            check("the key \(number) opens \(tool.rawValue)", tools.open == tool)
            read(tool.rawValue, expecting: expected)
            panel.makeFirstResponder(nil)
            key("\u{7F}", 51)
            await pause(0.5)
        }
        check("Delete goes back to the bench", tools.open == nil && target.controller.state == .expanded)
        key("\u{1B}", 53)
        await pause(0.3)
        check("Escape closes it", target.controller.state != .expanded)
        await pause(0.5)
        check("the keyboard goes back to the app in use", !panel.isKeyWindow && !panel.canBecomeKey && NSWorkspace.shared.frontmostApplication?.processIdentifier == front)
        check("the notch is still there", panel.isVisible)

        // The looks with Increase Contrast, without changing the setting of this Mac.
        key("1", 18, .command)
        // Over plain white, the hardest ground for light text.
        let white = backdrop(for: target)
        show(AnyView(Color.white), in: white, behind: target)
        for (name, isForced) in [("contrast", true), ("normal", false)] {
            tabs.forcesContrast = isForced
            for tab in NotchTab.allCases {
                show(tab)
                await hold(target, open: true)
                write("SHOT \(name) \(tab)")
                await pause(0.6)
            }
        }
        white.close()
        await hold(target, open: false)
    }
}
#endif
