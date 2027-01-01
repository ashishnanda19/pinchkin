#if DEBUG
import AppKit
import Core

/// Debug builds only. `scripts/probe.sh spaces` starts a small test app when this asks for it with `RUN`.
extension NotchCoordinator {
    /// Keeps the panel open as if the pointer lay on the notch, or closes it again.
    public func probeHold(_ isOpen: Bool) {
        guard let target = panels.values.first(where: { $0.anchor.kind == .notch }) ?? panels.values.first else { return }
        let notch = target.anchor.closed
        target.simulatedPointer = isOpen ? CGPoint(x: notch.midX, y: notch.midY) : CGPoint(x: notch.midX, y: notch.minY - 700)
        target.refreshPointer()
    }

    public func runSpacesProbe(write: @escaping (String) -> Void) async {
        func check(_ name: String, _ ok: Bool) { write("\(ok ? "PASS" : "FAIL") \(name)") }
        func wait(_ seconds: Double, until done: () -> Bool) async -> Bool {
            let start = ContinuousClock.now
            while !done() {
                if ContinuousClock.now - start > .seconds(seconds) { return false }
                try? await Task.sleep(for: .milliseconds(50))
            }
            return true
        }
        try? await Task.sleep(for: .seconds(1))
        guard let panel = panels.values.first(where: { $0.anchor.screenFrame.origin == .zero }) else { return write("FAIL no panel") }
        check("shown on the desktop", panel.controller.state != .hidden && panel.panel.isVisible)
        settings.hidesInFullScreen = true
        try? await Task.sleep(for: .seconds(1.2))
        check("still shown there with the setting on", panel.controller.state != .hidden)
        write("RUN full 5")
        check("hides in a full-screen Space", await wait(12) { panel.controller.state == .hidden && !panel.panel.isVisible })
        try? await Task.sleep(for: .seconds(1.2))
        openForKeyboard()
        check("the menu opens it there all the same", await wait(1) { panel.controller.state == .expanded && panel.panel.isVisible })
        try? await Task.sleep(for: .seconds(0.4))
        panel.controller.handle(.dismissed)
        check("closed, it hides again", await wait(3) { panel.controller.state == .hidden })
        check("comes back on the desktop", await wait(12) { panel.controller.state != .hidden && panel.panel.isVisible })
        try? await Task.sleep(for: .seconds(2))
        check("reports nobody while there is no other notch app", neighbour.name == nil)
        write("RUN notch 7")
        check("notices another app in the notch", await wait(9) { neighbour.name != nil })
        write("INFO it is called \(neighbour.name ?? "nothing")")
        check("notices that it is gone", await wait(14) { neighbour.name == nil })
        write("DONE")
    }
}
#endif
