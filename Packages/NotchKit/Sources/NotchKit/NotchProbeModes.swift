#if DEBUG
import AppKit
import Core
import SwiftUI
import Synchronization
import Today

private struct ProbeStripes: View {
    let first: Color
    let second: Color

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(first))
            for x in stride(from: -size.height, to: size.width, by: 28) {
                var line = Path()
                line.move(to: CGPoint(x: x, y: size.height))
                line.addLine(to: CGPoint(x: x + size.height, y: 0))
                context.stroke(line, with: .color(second), lineWidth: 9)
            }
            for y in stride(from: 20, to: size.height, by: 44) {
                context.draw(Text("Text in the window behind the glass, 12:41").font(.system(size: 26, weight: .bold)).foregroundStyle(.red),
                             at: CGPoint(x: size.width / 2, y: y))
            }
        }
    }
}

/// Bright hues side by side, the hardest case for text on glass after plain white.
private struct ProbeColours: View {
    var body: some View {
        LinearGradient(colors: [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .pink], startPoint: .leading, endPoint: .trailing)
            .overlay {
                VStack(spacing: 14) {
                    ForEach(0..<8, id: \.self) { row in
                        HStack(spacing: 26) { ForEach(0..<16, id: \.self) { _ in Circle().fill(row.isMultiple(of: 2) ? .white : .black).frame(width: 12) } }
                    }
                }
            }
    }
}

/// Stripes that slide without pause. Core Animation moves them outside this process, so they do not count as our cost.
private final class ProbeMovingStripes: NSView {
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.white.cgColor
        for i in 0..<40 {
            let stripe = CALayer()
            stripe.backgroundColor = NSColor(hue: CGFloat(i % 8) / 8, saturation: 0.8, brightness: 0.9, alpha: 1).cgColor
            stripe.frame = CGRect(x: CGFloat(i) * 32 - 320, y: 0, width: 14, height: 400)
            let slide = CABasicAnimation(keyPath: "transform.translation.x")
            (slide.fromValue, slide.toValue, slide.duration, slide.repeatCount) = (0, 256, 2, .infinity)
            stripe.add(slide, forKey: "slide")
            layer?.addSublayer(stripe)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("ProbeMovingStripes is only created in code") }
}

/// Notes at every refresh of the display when the main thread got its turn and how tall the panel was.
@MainActor
private final class ProbeFrames: NSObject {
    private var link: CADisplayLink?
    private(set) var frames: [(time: CFTimeInterval, late: CFTimeInterval, height: Double)] = []

    func start(on view: NSView) {
        frames.removeAll(keepingCapacity: true)
        link = view.displayLink(target: self, selector: #selector(tick))
        link?.add(to: .main, forMode: .common)
    }

    func stop() { link?.invalidate() }

    @objc private func tick(_ link: CADisplayLink) {
        frames.append((link.timestamp, CACurrentMediaTime() - link.timestamp, Double(bitPattern: NotchShape.lastHeight.load(ordering: .relaxed))))
    }
}

/// More debug runs: one for pictures of the awkward cases, one for movement over different windows, one for processor and memory cost.
extension NotchCoordinator {
    func hold(_ target: NotchPanelController, open: Bool) async {
        let closed = target.anchor.closed
        target.simulatedPointer = CGPoint(x: closed.midX, y: open ? closed.midY : closed.minY - 600)
        target.refreshPointer()
        try? await Task.sleep(for: .seconds(1.4))
    }

    /// A window directly behind the panel, wider than it.
    func backdrop(for target: NotchPanelController) -> NSPanel {
        let window = NSPanel(contentRect: target.panel.frame.insetBy(dx: -60, dy: 0), styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.level = NSWindow.Level(rawValue: target.panel.level.rawValue - 1)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        return window
    }

    func show(_ view: AnyView, in window: NSPanel, behind target: NotchPanelController) {
        window.contentView = NSHostingView(rootView: view)
        window.orderFrontRegardless()
        target.panel.orderFrontRegardless()
    }

    /// Opens or closes the panel as the pointer would.
    public func holdForProbe(open: Bool) async {
        guard let target = panels.values.first else { return }
        await hold(target, open: open)
    }

    /// Opens and closes the panel over a white, a dark and a colourful window, for a screen recording.
    public func runMotionProbe(write: @escaping (String) -> Void) async {
        try? await Task.sleep(for: .seconds(1))
        guard let target = panels.values.first(where: { $0.anchor.kind == .notch }) else { return write("FAIL no notch panel") }
        let window = backdrop(for: target)
        for view in [AnyView(Color.white), AnyView(Color(white: 0.1)), AnyView(ProbeColours())] {
            show(view, in: window, behind: target)
            await hold(target, open: false)
            await hold(target, open: true)
            await hold(target, open: false)
        }
        window.close()
        write("DONE")
    }

    /// How evenly the panel moves: of all refreshes of the display between its first and last step, how many had no new step.
    /// The window server's own drawing is not seen here. Takes about 25 seconds.
    public func runSmoothProbe(write: @escaping (String) -> Void) async {
        try? await Task.sleep(for: .seconds(2))
        guard let target = panels.values.first(where: { $0.anchor.kind == .notch }), let view = target.panel.contentView, let screen = target.panel.screen
        else { return write("FAIL no notch panel") }
        let rate = Double(screen.maximumFramesPerSecond), frames = ProbeFrames()
        write("INFO the display shows up to \(Int(rate)) pictures a second")
        await hold(target, open: false)
        for open in Array(repeating: [true, false], count: 8).joined() {
            frames.start(on: view)
            await hold(target, open: open)
            frames.stop()
            let all = frames.frames
            func change(_ index: Int) -> Double { abs(all[index].height - all[index - 1].height) }
            // The movement before can still settle by less than anyone can see, and then the pointer has to rest first.
            let begin = all.indices.dropFirst().first { change($0) > 0.05 } ?? all.endIndex
            let steps = (begin..<all.endIndex).filter { change($0) > 0 }
            guard let first = steps.first, let last = steps.last, last > first else { write("FAIL no movement seen"); continue }
            let times = steps.map { all[$0].time }, length = all[last].time - all[first].time
            let due = Int((length * rate).rounded()), longest = zip(times, times.dropFirst()).map { $1 - $0 }.max() ?? 0
            write("INFO \(open ? "opening" : "closing"): \(steps.count - 1) of \(due) steps in \(Int(length * 1000)) ms, longest wait \(String(format: "%.1f", longest * 1000)) ms, "
                + "main thread at most \(String(format: "%.1f", (all[first...last].map(\.late).max() ?? 0) * 1000)) ms late")
        }
        write("DONE")
    }

    /// Pictures of every sample track, then of the pill, by pretending the screen has no notch.
    public func runLooksProbe(write: @escaping (String) -> Void, next: () -> Void) async {
        func shot(_ name: String) async {
            write("SHOT \(name)")
            try? await Task.sleep(for: .seconds(0.7))
        }
        try? await Task.sleep(for: .seconds(1))
        guard let target = panels.values.first(where: { $0.anchor.kind == .notch }),
              let real = NSScreen.screens.compactMap(ScreenInfo.init).first(where: { $0.id == panels.first { $0.value === target }?.key })
        else { return write("FAIL no notch panel") }
        // A striped window behind the panel shows whether the glass bends what is behind it.
        let stripes = backdrop(for: target)
        await hold(target, open: true)
        let backgrounds: [(String, AnyView)] = [
            ("glass on light", AnyView(ProbeStripes(first: .white, second: .blue))),
            ("glass on dark", AnyView(ProbeStripes(first: .black, second: .orange))),
            ("glass on white", AnyView(ProbeStripes(first: .white, second: .white))),
            ("glass on plain white", AnyView(Color.white)),
            ("glass on colours", AnyView(ProbeColours())),
        ]
        for (name, view) in backgrounds {
            show(view, in: stripes, behind: target)
            try? await Task.sleep(for: .seconds(0.6))
            await shot(name)
            write("INFO \(name): bending glass \(target.lens.isShowing), first picture after "
                + (target.lens.firstPictureDelay.map { "\(Int($0 / .milliseconds(1))) ms" } ?? "never"))
            write("INFO \(name): our app active \(NSApp.isActive), panel key \(target.panel.isKeyWindow), "
                + "focused app \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "none")")
        }
        show(AnyView(Color.white), in: stripes, behind: target)
        for (tab, name) in [(NotchTab.today, "calendar on white"), (.files, "files on white")] {
            self.show(tab)
            try? await Task.sleep(for: .seconds(1.2))
            await shot(name)
        }
        self.show(NotchTab.music)
        stripes.close()
        for name in ["long title", "hindi", "live"] {
            next()
            try? await Task.sleep(for: .seconds(name == "long title" ? 3 : 0.8))
            await shot(name)
        }
        next()
        battery.pretend(BatteryState(level: 58, isCharging: true, isPluggedIn: true, minutes: 50))
        try? await Task.sleep(for: .seconds(1))
        await shot("battery charging")
        battery.pretend(BatteryState(level: 9, isCharging: false, isPluggedIn: false, minutes: 20))
        try? await Task.sleep(for: .seconds(1))
        await shot("battery low")

        let plain = ScreenInfo(id: real.id, frame: real.frame, menuBarHeight: real.menuBarHeight, safeTop: 0,
                               leftArea: .zero, rightArea: .zero, isMain: true)
        apply([plain])
        guard let pill = panels[real.id], pill.anchor.kind == .pill else { return write("FAIL no pill (is the pill setting off?)") }
        write("\(target.panel.isVisible ? "FAIL" : "PASS") the old panel closes when the screen changes")
        await hold(pill, open: false)
        await shot("pill peek")
        await hold(pill, open: true)
        await shot("pill expanded")
        apply([real])
        write("\(panels[real.id]?.anchor == target.anchor ? "PASS" : "FAIL") the notch panel returns when the screen changes back")
        write("DONE")
    }

    /// Processor time and memory in each resting situation. Takes about 50 seconds.
    public func runCostProbe(write: @escaping (String) -> Void, togglePlayback: () -> Void) async {
        func cpuSeconds() -> Double {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
            return seconds(usage.ru_utime) + seconds(usage.ru_stime)
        }
        func footprintMB() -> Double {
            var info = task_vm_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
            let result = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
                }
            }
            return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : .nan
        }
        func measure(_ name: String, limit: Double?, seconds: Double = 5) async {
            // The user's own pointer over the panel costs time too, so the reading says how much it moved.
            func moves() -> UInt32 { CGEventSource.counterForEventType(.combinedSessionState, eventType: .mouseMoved) }
            let (cpu, start, moved) = (cpuSeconds(), ContinuousClock.now, moves())
            try? await Task.sleep(for: .seconds(seconds))
            let percent = (cpuSeconds() - cpu) / ((ContinuousClock.now - start) / .seconds(1)) * 100
            let verdict = limit.map { percent < $0 ? "PASS" : "FAIL" } ?? "INFO"
            write("\(verdict) \(name): \(String(format: "%.2f", percent))% CPU, \(String(format: "%.0f", footprintMB())) MB, \(moves() &- moved) pointer movements")
        }
        try? await Task.sleep(for: .seconds(2))
        guard let target = panels.values.first else { return write("FAIL no panel") }
        await hold(target, open: false)
        await measure("peek, playing", limit: nil)
        for round in 1...3 {
            let before = cpuSeconds()
            await hold(target, open: true)
            try? await Task.sleep(for: .seconds(1))
            let opened = cpuSeconds()
            await hold(target, open: false)
            try? await Task.sleep(for: .seconds(1))
            write("INFO panel \(round): opening \(String(format: "%.0f", (opened - before) * 1000)) ms of CPU, closing \(String(format: "%.0f", (cpuSeconds() - opened) * 1000)) ms")
        }
        await hold(target, open: true)
        await measure("open, playing", limit: nil)
        let moving = backdrop(for: target)
        moving.contentView = ProbeMovingStripes()
        moving.orderFrontRegardless()
        target.panel.orderFrontRegardless()
        try? await Task.sleep(for: .seconds(1))
        await measure("open, playing, movement behind", limit: nil)
        moving.close()
        togglePlayback()
        // Let the icon swap and, later, the closing animation finish: these are resting costs.
        try? await Task.sleep(for: .seconds(2))
        await measure("open, paused", limit: nil)
        await hold(target, open: false)
        try? await Task.sleep(for: .seconds(6))
        write("\(target.controller.state == .idle ? "PASS" : "FAIL") after a long pause the state is \(target.controller.state.rawValue)")
        await measure("idle (budget 1%)", limit: 1, seconds: 8)
        await measure("idle again", limit: 1, seconds: 8)
        write("DONE")
    }
}
#endif
