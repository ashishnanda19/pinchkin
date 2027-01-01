import AppKit
import Core
import NowPlaying
import Observation
import Shelf
import Today
import Tools

/// Keeps one panel per eligible screen and rebuilds panels when the displays change.
@MainActor
public final class NotchCoordinator {
    let store: PlaybackStore
    let volume: VolumeStore
    private var heights: [CGFloat] = []
    let settings: AppSettings
    let shelf: ShelfStore
    private let calendar: CalendarStore
    let battery: BatteryStore
    let tools: ToolBox
    let shelfActions: ShelfActions
    let tabs = PanelTabs()
    let dispatcher: ActionDispatcher
    private(set) var panels: [CGDirectDisplayID: NotchPanelController] = [:]
    /// Called when a panel opens.
    public var onOpen: (() -> Void)?
    /// True for a notch, false for a pill, nil if no display shows either.
    public var hasHardwareNotch: Bool? { panels.isEmpty ? nil : panels.values.contains { $0.anchor.kind == .notch } }
    /// Another app that draws in the notch.
    public let neighbour = NotchNeighbour()
    private var running: NSKeyValueObservation?
    private var looking: Task<Void, Never>?
    private var checking: Task<Void, Never>?
    /// What was open before a coding agent asked, and whether the panel was open.
    private var before: (tab: NotchTab, tool: Tool?, wasOpen: Bool)?
    private var asking: Task<Void, Never>?
    private var observers: [(NotificationCenter, any NSObjectProtocol)] = []

    public init(store: PlaybackStore, volume: VolumeStore, settings: AppSettings, calendar: CalendarStore, battery: BatteryStore, tools: ToolBox, shelf: ShelfStore, shelfActions: ShelfActions, dispatcher: ActionDispatcher) {
        (self.shelf, self.shelfActions, self.calendar, self.battery, self.tools) = (shelf, shelfActions, calendar, battery, tools)
        (self.store, self.volume) = (store, volume)
        self.settings = settings
        self.dispatcher = dispatcher
    }

    public func start() {
        tools.onSize = { [weak self] in
            self?.panels.values.forEach { $0.updateActiveRect() }
            self?.endAttentionIfLeft()
        }
        store.onChange = { [weak self] snapshot in
            self?.panels.values.forEach { $0.controller.update(with: snapshot) }
        }
        tools.agents.onWaiting = { [weak self] in self?.agentsWait($0) }
        followGlance()
        followMusic()
        followNotices()
        let workspace = NSWorkspace.shared.notificationCenter
        observe(.default, NSApplication.didChangeScreenParametersNotification) { $0.refresh() }
        observe(workspace, NSWorkspace.didWakeNotification) { $0.refresh() }
        // Every full-screen app has a Space of its own.
        observe(workspace, NSWorkspace.activeSpaceDidChangeNotification) { $0.checkFullScreen() }
        // The notifications for starting and quitting leave out menu bar apps, and most notch apps are of that kind.
        running = NSWorkspace.shared.observe(\.runningApplications) { [weak self] _, _ in
            Task { @MainActor in self?.lookForNeighbour() }
        }
        followSettings()
        refresh()
        lookForNeighbour()
    }

    public func show(_ tab: NotchTab) {
        guard tab != tabs.selected else { return }
        tabs.selected = tab
        shelf.clearSelection()
        shelfActions.releaseKeys()
        // A text field of a tool is gone with its tab. Otherwise the keys of the user would go nowhere, and the panel would stay open.
        panels.values.forEach { $0.endTyping() }
        updateCalendar()
        panels.values.forEach { $0.updateActiveRect() }
        endAttentionIfLeft()
    }

    /// Whoever goes back or to another tab has seen the question. The panel may then close as usual, and the question waits at the closed notch.
    private func endAttentionIfLeft() {
        guard tabs.selected != .tools || tools.open != .agents else { return }
        panels.values.forEach { $0.controller.handle(.attention(false)) }
    }

    private func openChanged() {
        updateCalendar()
        goBack()
        if panels.values.contains(where: { $0.controller.state == .expanded }) { onOpen?() } else if settings.hidesInFullScreen { checkFullScreen() }
    }

    private var isOpen: Bool { panels.values.contains { [.expanded, .dropTarget].contains($0.controller.state) } }

    /// Opens the notch for every question of a coding agent, on the screen in use, until it is answered or the agent asks in its own window.
    /// An open panel turns to the question by itself. Only someone who types, drops a file or reads from the prompter is let finish first, and sees a red dot until then.
    private func agentsWait(_ isWaiting: Bool) {
        asking?.cancel()
        guard isWaiting else {
            panels.values.forEach { $0.controller.handle(.attention(false)) }
            return goBack()
        }
        asking = Task { [weak self] in
            while let self, tools.prompter.isPlaying || panels.values.contains(where: \.isBusy) { do { try await Task.sleep(for: .milliseconds(200)) } catch { return } }
            guard let self, !Task.isCancelled, tools.agents.waiting > 0 else { return }
            bringQuestion()
        }
    }

    private func bringQuestion() {
        guard let panel = panels.values.first(where: { $0.controller.state == .expanded }) ?? panelInUse else { return }
        // A second question while the first one shows comes from the same place.
        if before == nil || tabs.selected != .tools || tools.open != .agents { before = (tabs.selected, tools.open, isOpen) }
        show(.tools)
        if tools.open != .agents {
            tools.perform(.show(.agents))
            panel.endTyping()
        }
        // The agent stands still until someone answers, so this comes on a full-screen app too.
        panel.controller.handle(.hide(false))
        panel.controller.handle(.attention(true))
    }

    /// Once all is answered, the panel shows again what it showed before: at once if the question came into the open panel, and otherwise when it has closed.
    private func goBack() {
        guard let last = before, tools.agents.waiting == 0, last.wasOpen || !isOpen else { return }
        before = nil
        guard tabs.selected == .tools, tools.open == .agents else { return }
        tools.perform(.show(last.tool))
        show(last.tab)
    }

    private func followNotices() {
        withObservationTracking {
            // On the screen in use. The others keep what they show.
            let shows = tools.notices.current != nil, panel = panelInUse
            for other in panels.values where !shows || other !== panel { other.controller.handle(.notice(false)) }
            if shows { panel?.controller.handle(.notice(true)) }
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.followNotices()
                self?.panels.values.forEach { $0.updateActiveRect() }
            }
        }
    }

    /// The row with the volume comes and goes with the music and with the speaker, and the rows of the shelf with its items.
    private func followMusic() {
        withObservationTracking { _ = (store.snapshot, volume.state, ShelfView.extra(shelf)) } onChange: { [weak self] in
            Task { @MainActor in
                self?.followMusic()
                self?.followMusicHeight()
            }
        }
    }

    private func followMusicHeight() {
        let extras = [NotchView.musicExtra(store, volume), ShelfView.extra(shelf)]
        guard extras != heights else { return }
        heights = extras
        panels.values.forEach { $0.updateActiveRect() }
    }

    private func followGlance() {
        withObservationTracking {
            let shows = tools.glance(hasMusic: false) != nil
            for panel in panels.values { panel.controller.handle(.glance(shows)) }
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.followGlance()
                self?.panels.values.forEach { $0.updateActiveRect() }
            }
        }
    }

    // MARK: Other apps

    /// A Space is still moving when macOS reports the change, so this looks again shortly after.
    private func checkFullScreen() {
        checking?.cancel()
        guard settings.hidesInFullScreen else {
            hide(on: [])
            return
        }
        checking = Task { [weak self] in
            for delay in [0, 0.3, 0.7] {
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard let self else { return }
                let windows = ListedWindow.all()
                hide(on: Set(panels.keys.filter { ListedWindow.isFullScreen(CGDisplayBounds($0), in: windows) }))
            }
        }
    }

    private func hide(on displays: Set<CGDirectDisplayID>) {
        for (id, panel) in panels {
            let isOpen = panel.controller.state == .expanded || panel.controller.state == .dropTarget
            if !displays.contains(id) { panel.controller.handle(.hide(false)) } else if !isOpen, panel.controller.state != .hidden { panel.controller.handle(.hide(true)) }
        }
    }

    /// Looks for another notch app. It needs a moment after its start, and only one that is there twice counts.
    public func lookForNeighbour() {
        looking?.cancel()
        looking = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            let first = self?.neighbours() ?? [:]
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard let self else { return }
            let name = neighbours().first { first[$0.key] != nil }?.value
            if neighbour.name != name { neighbour.name = name }
        }
    }

    private func neighbours() -> [pid_t: String] {
        let windows = ListedWindow.all(), main = CGDisplayBounds(CGMainDisplayID())
        var found: [pid_t: String] = [:]
        for (id, panel) in panels {
            // AppKit counts from the bottom, the window list from the top.
            let closed = panel.anchor.closed, notch = CGRect(x: closed.minX, y: main.height - closed.maxY, width: closed.width, height: closed.height)
            for window in ListedWindow.onNotch(notch, display: CGDisplayBounds(id), in: windows) where window.pid != getpid() {
                // Parts of macOS, such as the recording controls, and another copy of this app are not meant.
                guard let app = NSRunningApplication(processIdentifier: window.pid), let bundle = app.bundleIdentifier, !bundle.hasPrefix("com.apple."), bundle != Bundle.main.bundleIdentifier else { continue }
                found[window.pid] = app.localizedName ?? bundle
            }
        }
        return found
    }

    private var panelInUse: NotchPanelController? { NSScreen.main.flatMap(ScreenInfo.init).flatMap { panels[$0.id] } ?? panels.values.first }

    /// For the keyboard and VoiceOver, on the screen in use.
    public func openForKeyboard() {
        guard let panel = panelInUse else { return }
        // Asked for in so many words, so it comes on a full-screen app too, and hides again when it closes.
        panel.controller.handle(.hide(false))
        panel.openForKeyboard()
    }

    /// Another app is about to come to the front.
    public func closeForApp() { panels.values.forEach { $0.closeForApp() } }

    /// The calendar and the tools work only while someone looks at them.
    private func updateCalendar() {
        let isOpen = panels.values.contains { $0.controller.state == .expanded }
        calendar.setInView(tabs.selected == .today && isOpen)
        tools.setInView(tabs.selected == .tools && isOpen)
    }

    /// Opens one tool from any app, ready for typing. Called again, it closes.
    public func open(_ tool: Tool) {
        if let panel = panels.values.first(where: { $0.panel.isKeyWindow }), tabs.selected == .tools, tools.open == tool { return panel.controller.handle(.dismissed) }
        show(.tools)
        tools.perform(.show(tool))
        openForKeyboard()
    }

    public func stop() {
        observers.forEach { $0.0.removeObserver($0.1) }
        observers.removeAll()
        running = nil
        looking?.cancel()
        checking?.cancel()
        asking?.cancel()
        store.onChange = nil
        tools.agents.onWaiting = nil
        panels.values.forEach { $0.close() }
        panels.removeAll()
    }

    private func refresh() {
        apply(NSScreen.screens.compactMap(ScreenInfo.init))
        checkFullScreen()
    }

    /// Panels whose geometry is unchanged are left alone, so repeated notifications cause no flicker.
    func apply(_ screens: [ScreenInfo]) {
        var wanted: [CGDirectDisplayID: NotchAnchor] = [:]
        for screen in screens { wanted[screen.id] = NotchAnchor(screen: screen, pillMode: settings.pillMode) }
        for (id, panel) in panels where wanted[id] != panel.anchor {
            panel.close()
            panels[id] = nil
        }
        for (id, anchor) in wanted where panels[id] == nil {
            panels[id] = NotchPanelController(display: id, anchor: anchor, store: store, volume: volume, settings: settings, tabs: tabs, calendar: calendar, battery: battery, tools: tools, shelf: shelf, shelfActions: shelfActions,
                                              dispatcher: dispatcher, onOpenChange: { [weak self] in self?.openChanged() })
            panels[id]?.controller.handle(.glance(tools.glance(hasMusic: false) != nil))
            Log.notch.info("panel on display \(id): \(String(describing: anchor.closed), privacy: .public)")
        }
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ act: @escaping @MainActor (NotchCoordinator) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { act(self) } }
        }
        observers.append((center, token))
    }

    private func followSettings() {
        withObservationTracking { _ = (settings.pillMode, settings.hidesInFullScreen) } onChange: { [weak self] in
            // onChange runs before the new value is stored, so read it on the next turn.
            Task { @MainActor in
                self?.refresh()
                self?.followSettings()
            }
        }
    }
}
