#if DEBUG
import AppKit
import Core
import Today

/// Debug builds only. Drives the running app through its states and writes what it measures,
/// without moving the pointer or needing any permission. Started by `scripts/probe.sh`.
extension NotchCoordinator {
    public var isPanelVisible: Bool { panels.values.contains { $0.panel.isVisible } }

    public func runProbe(write: @escaping (String) -> Void, isPlaying: @escaping () -> Bool, position: @escaping () -> TimeInterval,
                         frontmostAtLaunch: pid_t?) async {
        let began = ContinuousClock.now
        // From here on the real pointer is ignored.
        for panel in panels.values {
            panel.simulatedPointer = CGPoint(x: panel.anchor.closed.midX, y: panel.anchor.closed.minY - 600)
            panel.refreshPointer()
        }
        func pause(_ seconds: Double) async {
            let start = ContinuousClock.now
            try? await Task.sleep(for: .seconds(seconds))
            let late = (ContinuousClock.now - start) / .seconds(1) - seconds
            write("INFO slept \(seconds) s, \(Int(late * 1000)) ms late, at \((ContinuousClock.now - began) / .milliseconds(1)) ms")
        }
        /// Milliseconds until the panel reaches a state, or nil after three seconds.
        func timeToReach(_ state: NotchState, _ controller: NotchController) async -> Int? {
            let start = ContinuousClock.now
            while controller.state != state {
                if ContinuousClock.now - start > .seconds(3) { return nil }
                try? await Task.sleep(for: .milliseconds(2))
            }
            return Int((ContinuousClock.now - start) / .milliseconds(1))
        }

        await pause(1.5)
        guard let target = panels.values.first(where: { $0.anchor.kind == .notch }) ?? panels.values.first else {
            write("FAIL no panel")
            return
        }
        let (anchor, panel) = (target.anchor, target.panel)

        func report(_ name: String, expected: NotchState) async {
            // macOS hides every panel for a moment while the user switches Spaces. It must come back by itself.
            let began = ContinuousClock.now
            while !panel.occlusionState.contains(.visible), ContinuousClock.now - began < .seconds(3) {
                try? await Task.sleep(for: .milliseconds(50))
            }
            let hidden = Int((ContinuousClock.now - began) / .milliseconds(1))
            if hidden > 20 { write("INFO \(name): waited \(hidden) ms for macOS to show the panel") }
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let active = target.tracking.activeRect.offsetBy(dx: panel.frame.minX, dy: panel.frame.minY)
            func onScreen() -> [[String: Any]] {
                CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
            }
            // While a screenshot or recording is taken, macOS covers the screen with a window that takes every click.
            // If it is still there after ten seconds the click check runs anyway and fails.
            let covered = ContinuousClock.now
            var windows = onScreen()
            while windows.contains(where: { $0[kCGWindowOwnerName as String] as? String == "screencapture" }),
                  ContinuousClock.now - covered < .seconds(10) {
                try? await Task.sleep(for: .milliseconds(100))
                windows = onScreen()
            }
            let coveredFor = Int((ContinuousClock.now - covered) / .milliseconds(1))
            if coveredFor > 90 { write("INFO \(name): waited \(coveredFor) ms for a screenshot overlay to close") }
            func hits(_ x: CGFloat, _ y: CGFloat) -> Bool {
                let number = NSWindow.windowNumber(at: CGPoint(x: x, y: y), belowWindowWithWindowNumber: 0)
                let owner = windows.first { $0[kCGWindowNumber as String] as? Int == number }
                write("INFO \(name): (\(Int(x)), \(Int(y))) hits \(owner?[kCGWindowOwnerName as String] ?? "nothing listed") level \(owner?[kCGWindowLayer as String] ?? "?")")
                return number == panel.windowNumber
            }
            let barY = anchor.closed.midY
            let inside = hits(active.midX, active.midY)
            if !inside {
                let ours = windows.contains { $0[kCGWindowNumber as String] as? Int == panel.windowNumber }
                write("INFO \(name): visible \(panel.isVisible), listed on screen \(ours), on active Space \(panel.isOnActiveSpace), "
                    + "occlusion \(panel.occlusionState.contains(.visible)), ignores mouse \(panel.ignoresMouseEvents)")
                for (dx, label) in [(-130.0, "left wing"), (-80, "left"), (80, "right"), (130, "right wing")] {
                    let hit = hits(active.midX + dx, active.midY)
                    write("INFO \(name): \(label) \(hit ? "takes" : "passes") clicks")
                }
            }
            // The flare reaches up to 12 pt beyond the body, but only at the very top edge.
            let beside = hits(active.minX - 16, barY) || hits(active.maxX + 16, barY)
            let below = hits(active.midX, active.minY - 8)
            let checks: [(String, Bool)] = [
                ("state is \(expected.rawValue)", target.controller.state == expected),
                ("shape takes clicks", inside), ("beside passes clicks", !beside), ("below passes clicks", !below),
                ("hover tracking is \(expected == .expanded ? "on" : "off")",
                 target.host.trackingAreas.isEmpty == (expected != .expanded)),
                ("not key", !panel.isKeyWindow), ("not main", !panel.isMainWindow), ("app not active", !NSApp.isActive),
                ("frontmost app is not us", front != ProcessInfo.processInfo.processIdentifier),
            ]
            // The user may switch apps during a run, so a change is reported with its name rather than failed.
            if front != frontmostAtLaunch {
                write("INFO \(name): frontmost app is now \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "none")")
            }
            write("INFO \(name): playback position \(position()) s, \((ContinuousClock.now - began) / .seconds(1)) s since launch")
            for (check, ok) in checks { write("\(ok ? "PASS" : "FAIL") \(name): \(check)") }
            write("SHOT \(name)")
        }
        func click(_ point: CGPoint) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
                panel.sendEvent(event)
            }
        }

        await report("peek", expected: .peek)
        await pause(1)

        target.simulatedPointer = CGPoint(x: anchor.closed.midX, y: anchor.closed.midY)
        target.refreshPointer()
        let opened = await timeToReach(.expanded, target.controller)
        write("\(opened.map { (100...300).contains($0) } == true ? "PASS" : "FAIL") hover opens after \(opened.map(String.init) ?? "more than 3000") ms (target 150)")
        await pause(1.2)
        await report("expanded", expected: .expanded)
        await pause(1)

        let open = NotchLayout.activeRect(for: .expanded, anchor: anchor, extra: NotchView.musicExtra(store, volume))
        // Centre of the play button, the middle control of the bottom row.
        let play = CGPoint(x: open.midX, y: open.minY + NotchLayout.contentBottom + NotchLayout.control / 2)
        let before = isPlaying()
        click(CGPoint(x: play.x - panel.frame.minX, y: play.y - panel.frame.minY))
        await pause(0.5)
        write("\(isPlaying() != before ? "PASS" : "FAIL") click on play/pause reaches the player")
        await report("paused", expected: .expanded)
        await pause(1)
        // Playing again, because ten seconds after a pause the closed panel shows no music.
        click(CGPoint(x: play.x - panel.frame.minX, y: play.y - panel.frame.minY))
        await pause(0.3)

        let header = NotchLayout.header(anchor), headerY = open.maxY - header.top - header.height / 2 - panel.frame.minY
        let firstTab = open.minX + NotchLayout.headerInset + NotchLayout.tabWidth / 2 - panel.frame.minX
        click(CGPoint(x: firstTab + 2 * (NotchLayout.tabWidth + NotchLayout.tabGap), y: headerY))
        await pause(0.6)
        write("\(tabs.selected == .files ? "PASS" : "FAIL") a click opens the files tab")
        await report("files", expected: .expanded)
        await pause(1)
        click(CGPoint(x: firstTab + NotchLayout.tabWidth + NotchLayout.tabGap, y: headerY))
        await pause(1)
        write("\(tabs.selected == .today ? "PASS" : "FAIL") a click opens the calendar tab")
        await report("calendar", expected: .expanded)
        await pause(1)
        click(CGPoint(x: firstTab, y: headerY))
        await pause(0.6)
        write("\(tabs.selected == .music ? "PASS" : "FAIL") a click goes back to the music")

        let content = (left: open.minX + NotchLayout.contentInset - panel.frame.minX, middle: open.midX - panel.frame.minX)
        // The middle of the bar is the middle of the panel.
        let volumeY = open.minY + NotchLayout.contentBottom + NotchLayout.control + NotchLayout.controlsGap + NotchLayout.volumeHeight / 2 - panel.frame.minY
        click(CGPoint(x: content.middle - VolumeControl.barWidth * 0.25, y: volumeY))
        await pause(0.3)
        write("\(abs((volume.state?.level ?? 0) - 0.25) < 0.03 ? "PASS" : "FAIL") a click on the bar sets the volume (\(volume.state?.level ?? -1))")
        click(CGPoint(x: content.middle - VolumeControl.barWidth / 2 - VolumeControl.gap - VolumeControl.side / 2, y: volumeY))
        await pause(0.3)
        write("\(volume.state?.isMuted == true ? "PASS" : "FAIL") a click on the speaker mutes")
        write("SHOT muted")
        await pause(0.6)
        click(CGPoint(x: content.middle + VolumeControl.barWidth * 0.1, y: volumeY))
        await pause(0.3)
        write("\(volume.state?.isMuted == false ? "PASS" : "FAIL") moving the bar brings the sound back")
        target.simulatedPointer = CGPoint(x: open.midX, y: open.minY + NotchLayout.contentBottom + NotchLayout.contentHeight + NotchLayout.volumeExtra - NotchLayout.artwork - NotchLayout.progressGap - NotchLayout.progressHeight / 2)
        await pause(0.5)
        write("SHOT timeline pointed")
        await pause(0.6)
        target.simulatedPointer = CGPoint(x: open.midX, y: volumeY + panel.frame.minY)
        await pause(0.5)
        write("SHOT volume pointed")
        await pause(0.6)
        target.simulatedPointer = CGPoint(x: anchor.closed.midX, y: anchor.closed.midY)

        // The button on the right of the notch.
        let stage = CGPoint(x: open.maxX - NotchLayout.headerInset - NotchLayout.control / 2 - panel.frame.minX - (battery.state == nil ? 0 : BatteryView.width + NotchLayout.tabGap + 4), y: headerY)
        let mode = settings.stageMode
        click(stage)
        await pause(0.5)
        write("\(settings.stageMode == mode.toggled(isPlaying: isPlaying()) ? "PASS" : "FAIL") click switches the Music Stage from \(mode.rawValue) to \(settings.stageMode.rawValue)")
        await report("stage on", expected: .expanded)
        await pause(1)
        click(stage)
        await pause(0.5)
        write("\(settings.stageMode == .off ? "PASS" : "FAIL") a second click turns the Music Stage off")
        await pause(1)

        target.simulatedPointer = CGPoint(x: open.midX, y: open.minY - 300)
        target.refreshPointer()
        let closed = await timeToReach(.peek, target.controller)
        write("\(closed.map { (350...600).contains($0) } == true ? "PASS" : "FAIL") leaving closes after \(closed.map(String.init) ?? "more than 3000") ms (target 400)")
        await pause(0.8)
        await report("closed again", expected: .peek)
        target.simulatedPointer = CGPoint(x: anchor.closed.midX, y: anchor.closed.midY)
        target.refreshPointer()
        await pause(1.2)
        // The samples name a player that does not exist, so nothing opens. The panel makes room all the same.
        click(CGPoint(x: content.left + NotchLayout.artwork / 2, y: open.maxY - NotchLayout.contentTop(anchor) - NotchLayout.artwork / 2 - panel.frame.minY))
        await pause(0.5)
        write("\(target.controller.state != .expanded ? "PASS" : "FAIL") a click on the cover makes room for the player")
        target.simulatedPointer = nil
        write("DONE")
    }
}
#endif
