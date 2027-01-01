// A stand-in for other apps, for `scripts/probe.sh spaces`. `full SECONDS` goes full screen, `notch SECONDS` draws in the notch.
import AppKit

final class Delegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow?
    private let previous = NSWorkspace.shared.frontmostApplication
    private let mode = CommandLine.arguments.dropFirst().first ?? "full"
    private let seconds = CommandLine.arguments.dropFirst(2).first.flatMap(Double.init) ?? 3

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let screen = NSScreen.screens.first else { exit(1) }
        let isFull = mode == "full"
        let frame = isFull ? NSRect(x: 500, y: 400, width: 600, height: 400) : NSRect(x: screen.frame.midX - 200, y: screen.frame.maxY - 60, width: 400, height: 60)
        let window = NSWindow(contentRect: frame, styleMask: isFull ? [.titled, .closable, .resizable] : .borderless, backing: .buffered, defer: false)
        (window.isReleasedWhenClosed, window.backgroundColor, window.title, window.delegate) = (false, .darkGray, "Test, closes by itself", self)
        self.window = window
        if isFull {
            window.collectionBehavior = .fullScreenPrimary
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            window.toggleFullScreen(nil)
        } else {
            window.level = .statusBar
            window.setFrame(frame, display: true)
            window.orderFrontRegardless()
            after(seconds) { exit(0) }
        }
        after(seconds + 12) { exit(2) }
    }

    func windowDidEnterFullScreen(_ notification: Notification) { after(seconds) { self.window?.toggleFullScreen(nil) } }

    func windowDidExitFullScreen(_ notification: Notification) {
        window?.close()
        previous?.activate()
        after(0.5) { exit(0) }
    }

    private func after(_ seconds: Double, _ act: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: act) }
}

let app = NSApplication.shared, delegate = Delegate()
app.setActivationPolicy(CommandLine.arguments.dropFirst().first == "notch" ? .accessory : .regular)
app.delegate = delegate
app.run()
