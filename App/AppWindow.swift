import AppKit
import SwiftUI

/// A normal window of this menu bar app. It gives the app that was in front its place back when it closes,
/// and nothing of it stays in memory.
@MainActor
class AppWindow: NSObject, NSWindowDelegate {
    private(set) var window: NSWindow?
    private let title: String
    private let size: CGSize
    private let style: NSWindow.StyleMask
    private let content: () -> AnyView
    private var previous: NSRunningApplication?

    init(title: String, size: CGSize, style: NSWindow.StyleMask, content: @escaping () -> AnyView) {
        (self.title, self.size, self.style, self.content) = (title, size, style, content)
    }

    func show() {
        if let front = NSWorkspace.shared.frontmostApplication, front != .current { previous = front }
        if window == nil { window = make() }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        // In front even if macOS lets another app keep the keyboard.
        window?.orderFrontRegardless()
    }

    func close() { window?.close() }

    /// For changes to the new window before it shows.
    func prepare(_ window: NSWindow, _ controller: NSHostingController<AnyView>) {}

    private func make() -> NSWindow {
        let window = ClosableWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: style.union([.titled, .closable, .fullSizeContentView]), backing: .buffered, defer: false)
        window.title = title
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        let controller = NSHostingController(rootView: content())
        prepare(window, controller)
        window.contentViewController = controller
        window.setContentSize(size)
        window.delegate = self
        window.center()
        return window
    }

    func windowWillClose(_ notification: Notification) {
        window?.contentViewController = nil
        window = nil
        guard NSApp.isActive, let previous, !previous.isTerminated else { return }
        NSApp.yieldActivation(to: previous)
        previous.activate(from: .current)
    }
}

/// A menu bar app has no File menu, so the window handles its own Command-W.
private final class ClosableWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "w" {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
