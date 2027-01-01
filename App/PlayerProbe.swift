#if DEBUG
import AppKit
import Core
import NotchKit

/// A plain ground for pictures of the whole screen, so that nothing of the user gets into them.
@MainActor
final class ProbeGround {
    private let window: NSWindow

    /// `lines` show whether something bends or blurs them.
    init(lines: Bool = false) {
        window = NSWindow(contentRect: NSScreen.screens.first?.frame ?? .zero, styleMask: .borderless, backing: .buffered, defer: false)
        // Above the windows of other apps, also of one that comes to the front meanwhile, and below ours.
        (window.isReleasedWhenClosed, window.ignoresMouseEvents, window.level) = (false, true, NSWindow.Level(NSWindow.Level.floating.rawValue - 1))
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let view = NSView()
        view.wantsLayer = true
        let sky = CAGradientLayer()
        sky.colors = [NSColor(red: 0.16, green: 0.2, blue: 0.32, alpha: 1).cgColor, NSColor(red: 0.72, green: 0.55, blue: 0.5, alpha: 1).cgColor]
        view.layer = sky
        if lines {
            let grid = CAShapeLayer(), path = CGMutablePath(), size = window.frame.size
            for x in stride(from: 0, to: size.width, by: 60) { path.addLines(between: [CGPoint(x: x, y: 0), CGPoint(x: x, y: size.height)]) }
            for y in stride(from: 0, to: size.height, by: 60) { path.addLines(between: [CGPoint(x: 0, y: y), CGPoint(x: size.width, y: y)]) }
            (grid.path, grid.strokeColor, grid.lineWidth) = (path, CGColor(gray: 1, alpha: 0.5), 2)
            sky.addSublayer(grid)
        }
        window.contentView = view
        window.orderFrontRegardless()
    }

    func close() { window.close() }
}

extension AppDelegate {
    /// The small player with a sample song: floating, dragged, closed, and on a lock screen that is only pretended.
    func runPlayerProbe(write: @escaping (String) -> Void) async {
        func check(_ name: String, _ ok: Bool) { write("\(ok ? "PASS" : "FAIL") \(name)") }
        func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        func wait(_ seconds: Double = 4, _ done: () -> Bool) async -> Bool {
            for _ in 0..<Int(seconds * 50) where !done() { await pause(0.02) }
            return done()
        }
        func shot(_ name: String) async {
            write("SHOT \(name)")
            await pause(0.7)
        }
        /// From the top left of the card.
        func send(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) {
            guard let window = miniPlayer.window else { return }
            let margin = (window.frame.width - PlayerCard.size.width) / 2
            guard let event = NSEvent.mouseEvent(with: type, location: CGPoint(x: margin + x, y: window.frame.height - margin - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) else { return }
            window.sendEvent(event)
        }
        func click(_ x: CGFloat, _ y: CGFloat) {
            send(.leftMouseDown, x, y)
            send(.leftMouseUp, x, y)
        }
        let front = NSWorkspace.shared.frontmostApplication, ground = ProbeGround()
        defer { ground.close() }
        check("a sample song plays", await wait { store.snapshot.track != nil && store.snapshot.isPlaying })
        check("there is no small player at first", miniPlayer.window == nil)
        dispatcher.send(.setPlayerFloats(true))
        check("it comes", await wait { miniPlayer.window?.isVisible == true })
        await pause(0.9)
        await shot("desktop")
        let middle = PlayerCard.size.width / 2, buttons = PlayerCard.size.height - 25
        let was = store.snapshot.isPlaying
        click(middle, buttons)
        check("a click pauses", await wait { store.snapshot.isPlaying != was })
        click(middle, buttons)
        check("and plays", await wait { store.snapshot.isPlaying == was })
        let song = store.snapshot.track?.id, place = miniPlayer.window?.frame
        click(middle + 42, buttons)
        check("the next song comes", await wait { store.snapshot.track?.id != song })
        // Dragging the timeline must move the song and not the window.
        send(.leftMouseDown, 120, 91)
        for step in 1...6 {
            send(.leftMouseDragged, 120 + CGFloat(step) * 12, 91)
            await pause(0.03)
        }
        send(.leftMouseUp, 192, 91)
        await pause(0.4)
        check("the timeline moves the song", (store.snapshot.position(at: .now) / (store.snapshot.track?.duration ?? 1)) > 0.4)
        check("and not the window", miniPlayer.window?.frame == place)
        check("it takes no keyboard, and the app in use stays in front", miniPlayer.window?.isKeyWindow == false && NSWorkspace.shared.frontmostApplication == front)
        miniPlayer.window?.setFrameOrigin(CGPoint(x: 300, y: 500))
        await pause(0.3)
        check("its place is kept", settings.playerPlace != nil)
        click(PlayerCard.size.width - 30, buttons)
        check("the cross closes it", await wait { miniPlayer.window == nil } && !settings.playerFloats)
        dispatcher.send(.setPlayerFloats(true))
        check("it comes back where it was", await wait { miniPlayer.window.map { abs($0.frame.minX - 300) < 1 && abs($0.frame.minY - 500) < 1 } == true })
        dispatcher.send(.setPlayerFloats(false))
        _ = await wait { miniPlayer.window == nil }

        settings.playerPlace = nil
        miniPlayer.pretendsLock = true
        await pause(0.4)
        check("the lock screen belongs to the Stage until the user chooses", miniPlayer.window == nil && settings.lockLook == .stage)
        dispatcher.send(.setLockLook(.player))
        check("chosen, it lies there", await wait { miniPlayer.window?.isVisible == true })
        if let frame = miniPlayer.window?.frame, let screen = NSScreen.screens.first?.frame {
            check("above the login and below the clock", frame.minY + 26 > screen.minY + 192 && frame.maxY < screen.minY + screen.height * 0.72)
        }
        await pause(0.9)
        await shot("lock")
        miniPlayer.pretendsLock = false
        await pause(0.28)
        await shot("gliding")
        await pause(0.6)
        check("after unlocking it floats on the desktop", miniPlayer.window?.isVisible == true && settings.playerFloats)
        await shot("unlocked")
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let before = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
        await pause(8)
        getrusage(RUSAGE_SELF, &usage)
        let after = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
        write("INFO the floating player uses \(String(format: "%.1f", (after - before) / 8 * 100)) % of one core")
        dispatcher.send(.setPlayerFloats(false))
        check("it can be closed there", await wait { miniPlayer.window == nil })
    }
}
#endif
