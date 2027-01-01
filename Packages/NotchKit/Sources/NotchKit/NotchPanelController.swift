import AppKit
import Core
import DesignSystem
import NowPlaying
import Observation
import Shelf
import SwiftUI
import Today
import Tools

/// Gives everything in a panel the same view of the pointer.
struct PointerSource: ViewModifier {
    let pointer: PanelPointer
    func body(content: Content) -> some View { content.environment(\.panelPointer, pointer) }
}

/// One screen's panel: window, state and pointer tracking.
@MainActor
final class NotchPanelController {
    let anchor: NotchAnchor
    let controller: NotchController
    let lens: BackdropLens
    let panel: NotchPanel
    /// Set only by the debug probes, which must not move the real pointer or react to it.
    var simulatedPointer: CGPoint?
    let host: FirstClickHostingView<ModifiedContent<NotchView, PointerSource>>
    let tracking = PointerTrackingView()
    let pointer: PanelPointer
    private let shelf: ShelfStore
    private let shelfActions: ShelfActions
    private let tabs: PanelTabs
    private let store: PlaybackStore
    private let volume: VolumeStore
    private let calendar: CalendarStore
    private let tools: ToolBox
    private let send: (AppAction) -> Void
    private var keyObserver: (any NSObjectProtocol)?
    /// The app that was in use before the panel took the keyboard.
    private var previousApp: NSRunningApplication?

    init(display: CGDirectDisplayID, anchor: NotchAnchor, store: PlaybackStore, volume: VolumeStore, settings: AppSettings, tabs: PanelTabs, calendar: CalendarStore, battery: BatteryStore, tools: ToolBox, shelf: ShelfStore, shelfActions: ShelfActions, dispatcher: ActionDispatcher, onOpenChange: @escaping () -> Void) {
        self.anchor = anchor
        (self.shelf, self.shelfActions, self.tabs, self.store, self.calendar, self.tools, self.volume, send) = (shelf, shelfActions, tabs, store, calendar, tools, volume, { dispatcher.send($0) })
        controller = NotchController(hoverDelay: { [settings] in .seconds(settings.hoverDelay) })
        let canvas = NotchLayout.canvas(for: anchor)
        panel = NotchPanel(frame: canvas)
        lens = BackdropLens(settings: settings, display: display, window: CGWindowID(panel.windowNumber))

        // The view is made before this object is complete.
        var onTyping: (Bool) -> Void = { _ in }
        var findPointer: () -> CGPoint? = { nil }
        pointer = PanelPointer { findPointer() }
        host = FirstClickHostingView(rootView: NotchView(
            controller: controller, lens: lens, store: store, volume: volume, settings: settings, shelf: shelf, tabs: tabs, calendar: calendar, battery: battery, tools: tools, anchor: anchor, send: { dispatcher.send($0) },
            onShelfClick: { shelfActions.takeKeys(near: anchor.closed, send: { dispatcher.send($0) }) },
            onTyping: { onTyping($0) }).modifier(PointerSource(pointer: pointer)))
        host.sizingOptions = []
        host.safeAreaRegions = []
        tracking.frame = CGRect(origin: .zero, size: canvas.size)
        host.frame = tracking.bounds
        host.autoresizingMask = [.width, .height]
        tracking.addSubview(host)
        panel.contentView = tracking
        panel.setFrame(canvas, display: true)

        onTyping = { [weak self] in self?.setTyping($0) }
        findPointer = { [weak self] in
            guard let self, panel.isVisible else { return nil }
            let place = simulatedPointer ?? NSEvent.mouseLocation
            return CGPoint(x: place.x - panel.frame.minX, y: panel.frame.maxY - place.y)
        }
        tracking.onPointer = { [weak self] inside in
            guard let self, simulatedPointer == nil else { return }
            controller.setPointerInside(inside)
        }
        tracking.registerForDraggedTypes(ShelfStore.acceptedTypes)
        tracking.canDrop = { $0 == .airDrop || shelf.canTake }
        tracking.onDrag = { [weak self] in self?.controller.handle($0 ? .fileDragEntered : .fileDragExited) }
        // This view counts from the bottom, SwiftUI from the top.
        tracking.onDragPoint = { [weak self] point in
            guard let self else { return }
            let files = NotchLayout.filesRect(anchor, extra: ShelfView.extra(shelf)).offsetBy(dx: -canvas.minX, dy: -canvas.minY)
            controller.dragPoint = point.map { CGPoint(x: $0.x - files.minX, y: files.maxY - $0.y) }
        }
        tracking.onSpot = { [weak self] in self?.controller.dropSpot = $0 }
        tracking.onDrop = { [weak self] pasteboard, spot in
            // Stay on the files, where the drop landed.
            tabs.selected = .files
            let taken = spot == .airDrop ? shelfActions.airDrop(from: pasteboard) : shelf.take(from: pasteboard)
            self?.controller.handle(.fileDropped)
            return taken
        }
        panel.onEscape = { [weak self] in self?.controller.handle(.dismissed) }
        panel.onKey = { [weak self] in self?.press($0) ?? false }
        keyObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.lostKeyboard() }
        }
        controller.onStateChange = { [weak self] in
            self?.stateChanged(to: $0)
            onOpenChange()
        }
        controller.update(with: store.snapshot)
        stateChanged(to: controller.state)
        lens.prepare()
    }

    var activeRect: CGRect {
        let extra = controller.state == .notice ? tools.notices.current?.height ?? 0 : NotchView.extra(for: controller.state == .dropTarget ? .files : tabs.selected, store: store, volume: volume, tools: tools, shelf: shelf)
        return NotchLayout.activeRect(for: controller.state, anchor: anchor, extra: extra, wing: tools.glance(hasMusic: controller.showsMusic) == nil ? NotchLayout.wing : NotchLayout.wideWing)
    }

    func updateActiveRect() {
        tracking.airDropRect = NotchLayout.airDropRect(anchor, extra: ShelfView.extra(shelf)).offsetBy(dx: -panel.frame.minX, dy: -panel.frame.minY)
        tracking.activeRect = activeRect.offsetBy(dx: -panel.frame.minX, dy: -panel.frame.minY)
        refreshPointer()
    }

    private func stateChanged(to state: NotchState) {
        if state == .hidden {
            panel.orderOut(nil)
        } else if !panel.isVisible {
            panel.orderFrontRegardless()
        }
        let isOpen = state == .expanded || state == .dropTarget
        host.tracksPointer = isOpen || state == .notice
        pointer.isOpen = host.tracksPointer
        if isOpen { lens.start() } else { lens.stop() }
        if state == .expanded { shelf.refresh() }
        if !isOpen {
            shelf.clearSelection()
            shelfActions.releaseKeys()
            giveKeyboardBack()
        }
        updateActiveRect()
    }

    // MARK: Keyboard

    /// Opens the panel without the pointer. It then has the keyboard until Escape, or until another window takes it.
    func openForKeyboard() {
        guard controller.state != .hidden else { return }
        panel.takesKeys = true
        controller.handle(.keyboard(true))
        // The keyboard comes without this, but the app in use could take it back at any moment, for example when Chrome
        // has loaded a page. VoiceOver follows the active app too.
        if let front = NSWorkspace.shared.frontmostApplication, front != .current { previousApp = front }
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    func closeForApp() {
        // The app from before must not come back in front of the one that opens.
        previousApp = nil
        controller.handle(.dismissed)
    }

    /// For a text field in a tool. The panel gets the keyboard, and the app in use stays the active one.
    func setTyping(_ isTyping: Bool) {
        if isTyping {
            guard controller.state == .expanded, !panel.isKeyWindow else { return }
            panel.takesKeys = true
            controller.handle(.keyboard(true))
            panel.makeKeyAndOrderFront(nil)
        } else if panel.takesKeys, previousApp == nil {
            // Someone who opened the panel by keyboard keeps it.
            giveKeyboardBack()
        }
    }

    /// True while it would be wrong to put something else in front of the user.
    var isBusy: Bool {
        // Two seconds without a key count as a pause.
        let isTyping = panel.isKeyWindow && panel.firstResponder is NSText && CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown) < 2
        return isTyping || controller.state == .dropTarget
    }

    /// The text field that had the keyboard is gone.
    func endTyping() { setTyping(false) }

    private func lostKeyboard() {
        panel.takesKeys = false
        controller.handle(.keyboard(false))
    }

    private func giveKeyboardBack() {
        panel.takesKeys = false
        if panel.isKeyWindow {
            // Only a window that leaves the screen gives up the keyboard.
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
        // If macOS never gave it the keyboard, nothing else tells that it is not wanted any more.
        controller.handle(.keyboard(false))
        guard let previous = previousApp else { return }
        previousApp = nil
        Task {
            // Quick Look or the settings may have the keyboard now. The app from before gets it when they close,
            // unless the user has gone to another app meanwhile.
            while NSApp.keyWindow != nil, NSWorkspace.shared.frontmostApplication == .current { try? await Task.sleep(for: .milliseconds(200)) }
            guard NSWorkspace.shared.frontmostApplication == .current, !previous.isTerminated else { return }
            NSApp.yieldActivation(to: previous)
            previous.activate(from: .current)
        }
    }

    /// Keys that the focused control has not used.
    private func press(_ event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command), let number = event.charactersIgnoringModifiers.flatMap(Int.init), NotchTab.allCases.indices.contains(number - 1) {
            send(.showTab(NotchTab.allCases[number - 1]))
            return true
        }
        // These work without "Keyboard navigation" of macOS, which is off by default and without which Tab does nothing.
        switch tabs.selected {
        case .files: return shelfActions.press(event, send: send)
        case .today:
            guard let step = event.specialKey == .leftArrow ? -1 : event.specialKey == .rightArrow ? 1 : nil else { return false }
            let day = calendar.offset + step
            if (0...CalendarStore.farthest).contains(day) { send(.calendar(.show(day: day))) }
        case .tools:
            guard !event.modifierFlags.contains(.command) else { return false }
            switch (tools.open, event.charactersIgnoringModifiers ?? "") {
            case (nil, let key):
                // In the order in which they lie there.
                guard key.count == 1, let number = "1234567890abc".firstIndex(of: Character(key)).map({ "1234567890abc".distance(from: "1234567890abc".startIndex, to: $0) }) else { return false }
                send(.tool(.show(Tool.allCases[number])))
            case (_, "\u{7F}"): send(.tool(.show(nil)))
            case (.prompter, " "): send(.tool(.prompter(tools.prompter.isPlaying ? .pause : .play)))
            default: return false
            }
        case .music:
            if let step = event.specialKey == .upArrow ? VolumeStore.step : event.specialKey == .downArrow ? -VolumeStore.step : nil {
                if let state = volume.state { send(.setVolume(min(max((state.isMuted ? 0 : state.level) + step, 0), 1))) }
                return true
            }
            guard let command: PlaybackCommand = event.charactersIgnoringModifiers == " " ? .togglePlayPause : event.specialKey == .leftArrow ? .previous : event.specialKey == .rightArrow ? .next : nil else { return false }
            if store.snapshot.canControl { send(.playback(command)) }
        }
        return true
    }

    func refreshPointer() {
        // The rect moved under a still pointer, so no enter or exit event may arrive.
        // One extra point covers the topmost pixel row, where the pointer sits at the screen edge.
        let rect = activeRect.insetBy(dx: 0, dy: -1)
        controller.setPointerInside(rect.contains(simulatedPointer ?? NSEvent.mouseLocation))
    }

    func close() {
        controller.invalidate()
        pointer.isOpen = false
        if let keyObserver { NotificationCenter.default.removeObserver(keyObserver) }
        keyObserver = nil
        giveKeyboardBack()
        lens.stop()
        (tracking.onPointer, tracking.onDrag, tracking.onSpot, tracking.onDragPoint, tracking.onDrop) = (nil, nil, nil, nil, nil)
        tracking.unregisterDraggedTypes()
        panel.orderOut(nil)
        panel.close()
    }
}
