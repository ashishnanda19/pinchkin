#if DEBUG
import AppKit
import Core

/// Debug builds only. Checks the Stage while other apps cover it, so it does not disturb whoever is using the Mac.
/// `scripts/probe.sh stage` photographs the window by its number.
extension StageCoordinator {
    public func runProbe(write: @escaping (String) -> Void, next: () -> Void, togglePlayback: () -> Void, seek: (TimeInterval) -> Void) async {
        func check(_ name: String, _ ok: Bool) { write("\(ok ? "PASS" : "FAIL") \(name)") }
        func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        ignoresCovering = true
        await pause(1.5)
        updateRunningForProbe()
        guard let window, let view, let screen = NSScreen.screens.first else { return write("FAIL no Stage window") }
        write("WINDOW \(window.windowNumber)")
        let icons = Int(CGWindowLevelForKey(.desktopIconWindow)), wall = Int(CGWindowLevelForKey(.desktopWindow))
        check("between the wallpaper and the icons", window.level.rawValue < icons && window.level.rawValue > wall)
        check("covers the screen", window.frame == screen.frame)
        check("our app is not active, the window not key", !NSApp.isActive && !window.isKeyWindow)
        var hits = 0
        for x in stride(from: screen.frame.minX + 20, to: screen.frame.maxX, by: 60) {
            for y in stride(from: screen.frame.minY + 20, to: screen.frame.maxY, by: 60)
            where NSWindow.windowNumber(at: CGPoint(x: x, y: y), belowWindowWithWindowNumber: 0) == window.windowNumber { hits += 1 }
        }
        check("takes no clicks", hits == 0 && window.ignoresMouseEvents)
        check("runs", view.isRunning)
        check("the poster and the names drift", view.isDrifting)
        for shot in 1...8 {
            write("SHOT \(shot)")
            await pause(0.5)
        }
        for (name, changes) in [("words only", [StageChange.poster(false)]), ("cover only", [.poster(true), .lyrics(false)]), ("strong light", [.lyrics(true), .glow(1.6)]), ("no light", [.glow(0)])] {
            changes.forEach(settings.apply)
            await pause(1.3)
            write("SHOT \(name)")
            await pause(0.6)
        }
        let desk = window
        write("SHOT before the lock")
        await pause(0.4)
        sinceInput = { 99 }
        pretendsLock = true
        await pause(1.2)
        check("moves to the lock screen", self.window !== desk && self.window?.frame == screen.frame && self.view === view && view.window === self.window)
        updateRunningForProbe()
        await pause(0.3)
        check("runs there and drifts", view.isRunning && view.isDrifting && self.window?.ignoresMouseEvents == true)
        check("does not keep the display on by itself", !awake.isOn)
        settings.apply(.keepsDisplayOn(true))
        await pause(0.2)
        write("INFO keeps the display on when asked, plugged in: \(awake.isOn)")
        if let locked = self.window { write("WINDOW \(locked.windowNumber)") }
        write("SHOT locked")
        await pause(0.7)
        sinceInput = { 0.1 }
        await pause(0.6)
        check("stays and opens the password field when someone types", view.isFieldOpen && self.window?.alphaValue == 1 && view.isRunning)
        sinceInput = { 99 }
        await pause(0.4)
        check("closes it again later", !view.isFieldOpen)
        settings.stageMode = .always
        togglePlayback()
        await pause(3)
        check("two seconds after a pause the lock screen is free", self.window === desk && !awake.isOn)
        togglePlayback()
        await pause(1)
        check("comes back when the music goes on", self.window !== desk && view.window === self.window)
        pretendsLock = false
        await pause(0.3)
        check("lets the display go off again", !awake.isOn)
        settings.apply(.keepsDisplayOn(false))
        check("comes back to the desktop", self.window === desk && view.window === desk && view.isRunning && view.isDrifting)
        settings.apply(.onLockScreen(false))
        pretendsLock = true
        await pause(0.2)
        check("stays away from the lock screen when switched off", self.window === desk)
        pretendsLock = false
        settings.apply(.onLockScreen(true))
        write("WINDOW \(desk.windowNumber)")
        write("SHOT after the lock")
        await pause(0.6)
        settings.apply(.hidesFromCapture(true))
        await pause(0.2)
        check("can be hidden from recordings", window.sharingType == .none)
        settings.apply(.savesEnergy(true))
        await pause(0.3)
        check("saving energy calms it", view.isCalm && !view.isDrifting)
        for change in [StageChange.hidesFromCapture(false), .savesEnergy(false), .glow(1), .displays(.all)] { settings.apply(change) }
        await pause(1.2)
        check("one Stage for each display", stageCount == NSScreen.screens.count)
        settings.apply(.displays(.chosen))
        await pause(0.4)
        check("no Stage while no display is chosen", stageCount == 0)
        if let main = StageScreen.connected.first { settings.apply(.display(main.id, isOn: true)) }
        await pause(1)
        check("a Stage on the chosen display", stageCount == 1 && self.window?.frame == screen.frame)
        settings.apply(.displays(.main))
        await pause(1.2)
        guard let window = self.window, let view = self.view else { return write("FAIL no Stage window after the changes") }
        updateRunningForProbe()
        write("WINDOW \(window.windowNumber)")
        let steps = view.steps
        let (cpu, start, gpu) = (processSeconds(), ContinuousClock.now, view.gpuSeconds)
        await pause(8)
        write("INFO Stage running: \(String(format: "%.2f", (processSeconds() - cpu) / ((ContinuousClock.now - start) / .seconds(1)) * 100))% CPU, "
            + "\(String(format: "%.0f", footprintMB())) MB, \(view.steps - steps) pictures in 8 s, "
            + "GPU \(String(format: "%.2f", (view.gpuSeconds - gpu) / ((ContinuousClock.now - start) / .seconds(1)) * 100))% of its time, \(String(format: "%.2f", (view.gpuSeconds - gpu) * 1000 / Double(max(view.steps - steps, 1)))) ms a picture")
        seek(60)
        await pause(1)
        write("SHOT after a jump")
        await pause(0.7)
        next()
        await pause(0.4)
        check("the cover melts into the next one", view.isMelting)
        let (melting, meltingGPU) = (ContinuousClock.now, view.gpuSeconds)
        // Skipping in the middle must go on from what is on screen, and take no longer than one change.
        next()
        await pause(0.35)
        write("SHOT changing")
        await pause(0.4)
        write("INFO two changes at once: GPU \(String(format: "%.2f", (view.gpuSeconds - meltingGPU) / ((ContinuousClock.now - melting) / .seconds(1)) * 100))% of its time")
        await pause(0.6)
        check("skipping does not queue", !view.isMelting)
        await pause(4)
        write("SHOT hindi")
        await pause(0.7)
        next()
        await pause(1.5)
        write("SHOT no artwork")
        await pause(1.5)
        togglePlayback()
        await pause(1.5)
        check("stops when paused", !(self.view?.isRunning ?? false))
        // Second by second, so a single busy moment is not mistaken for a steady cost.
        let drawn = view.steps
        var resting: [String] = []
        for _ in 0..<4 {
            let before = processSeconds()
            await pause(1)
            resting.append(String(format: "%.2f", (processSeconds() - before) * 100))
        }
        write("INFO paused, each second: \(resting.joined(separator: ", "))% CPU, \(view.steps - drawn) pictures")
        // Pausing closed the Stage, so playing builds it again. The third track from here has the longest word.
        next(); next(); next()
        await pause(0.5)
        for round in 1...3 {
            let before = processSeconds()
            togglePlayback()
            await pause(2)
            write("INFO opening \(round): \(String(format: "%.0f", (processSeconds() - before) * 1000)) ms of CPU in the first 2 s")
            if round == 1, let window = self.window {
                write("WINDOW \(window.windowNumber)")
                seek(17.8)
                await pause(1)
                write("SHOT long word")
                await pause(0.7)
            }
            togglePlayback()
            await pause(1.5)
        }
        stop()
        write("DONE")
    }

    /// Only how it looks on the lock screen, The desktop is behind it here, not the lock screen.
    public func runLockLookProbe(write: @escaping (String) -> Void) async {
        ignoresCovering = true
        sinceInput = { 99 }
        try? await Task.sleep(for: .seconds(1.2))
        pretendsLock = true
        try? await Task.sleep(for: .seconds(0.8))
        updateRunningForProbe()
        guard let window else { return write("FAIL no Stage window") }
        write("WINDOW \(window.windowNumber)")
        for shot in 1...3 {
            sinceInput = shot == 2 ? { 0.1 } : { 99 }
            try? await Task.sleep(for: .seconds(0.5))
            write("SHOT \(shot)")
            try? await Task.sleep(for: .seconds(1.3))
        }
        pretendsLock = false
        write("DONE")
    }

    /// Photographs the Stage with the song that is playing now. Changes nothing in the player.
    /// Runs although windows of other apps cover it.
    public func probeUncovered() {
        ignoresCovering = true
        updateRunningForProbe()
    }

    public func runLiveProbe(write: @escaping (String) -> Void) async {
        ignoresCovering = true
        try? await Task.sleep(for: .seconds(1.2))
        updateRunningForProbe()
        guard let window else { return write("FAIL no Stage window") }
        write("WINDOW \(window.windowNumber)")
        for shot in 1...8 {
            write("SHOT live \(shot)")
            try? await Task.sleep(for: .seconds(0.9))
        }
        let cpu = processSeconds(), start = ContinuousClock.now
        try? await Task.sleep(for: .seconds(8))
        write("INFO Stage with this song: \(String(format: "%.2f", (processSeconds() - cpu) / ((ContinuousClock.now - start) / .seconds(1)) * 100))% CPU, \(String(format: "%.0f", footprintMB())) MB")
        write("DONE")
    }

    private func processSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
    }

    private func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : .nan
    }
}
#endif
