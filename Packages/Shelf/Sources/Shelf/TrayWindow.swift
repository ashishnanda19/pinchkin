import AppKit
import Core
import Observation
import SwiftUI

/// The window of the tray. It floats above other windows, never takes the keyboard, and stays where the user puts it.
@MainActor
public final class TrayWindow {
    private let store: TrayStore
    private let settings: AppSettings
    private let send: (AppAction) -> Void
    private var panel: TrayPanel?
    private var leaving: Task<Void, Never>?

    public init(store: TrayStore, settings: AppSettings, send: @escaping (AppAction) -> Void) { (self.store, self.settings, self.send) = (store, settings, send) }

    public func perform(_ command: TrayCommand) {
        store.perform(command)
        refresh()
    }

    /// Lets the tray go when its last item has left the shelf.
    private func follow() {
        withObservationTracking { _ = store.items } onChange: { [weak self] in Task { @MainActor in
            guard let self, self.panel != nil else { return }
            self.follow()
            self.refresh()
        } }
    }

    private func refresh() {
        if store.isEmpty { return leave() }
        leaving?.cancel()
        leaving = nil
        if panel == nil {
            let new = TrayPanel(store: store, place: place, send: send)
            new.onMove = { [settings] in settings.trayPlace = $0 }
            panel = new
            new.orderFrontRegardless()
            follow()
        }
        panel?.face.isHere = true
    }

    private func leave() {
        guard let panel, leaving == nil else { return }
        panel.face.isHere = false
        leaving = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard let self else { return }
            store.perform(.close)
            self.panel?.orderOut(nil)
            self.panel = nil
            leaving = nil
        }
    }

    public func close() {
        panel?.orderOut(nil)
        panel = nil
    }

    /// Top left corner: where the user has put it, if that is still on a screen, and otherwise on the right of the screen in use.
    private var place: CGPoint {
        if let last = settings.trayPlace, NSScreen.screens.contains(where: { $0.visibleFrame.insetBy(dx: -40, dy: -4).contains(CGRect(x: last.x, y: last.y - 120, width: 100, height: 120)) }) { return last }
        let area = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero
        return CGPoint(x: area.maxX - TrayView.closed.width - 90, y: area.maxY - 150)
    }

    /// Where something that flies in should land, in screen coordinates.
    public var landing: CGPoint {
        let corner = panel.map { CGPoint(x: $0.frame.minX + TrayPanel.margin, y: $0.frame.maxY - TrayPanel.margin) } ?? place
        return CGPoint(x: corner.x + (store.isExpanded ? TrayView.open : TrayView.closed).width / 2, y: corner.y - 85)
    }

    #if DEBUG
    // For the probe only.
    public var window: NSWindow? { panel }
    public var count: Int { store.items.count }
    public var isExpanded: Bool { store.isExpanded }
    #endif
}

@MainActor
@Observable
final class TrayFace {
    var isHere = false
    var isTargeted = false
}

/// As large as the open tray with its shadow. The empty part lets clicks through, because it is clear.
private final class TrayPanel: NSPanel {
    static let margin: CGFloat = 24
    let face = TrayFace()
    var onMove: (CGPoint) -> Void = { _ in }
    private var moves: (any NSObjectProtocol)?

    init(store: TrayStore, place: CGPoint, send: @escaping (AppAction) -> Void) {
        let size = CGSize(width: TrayView.open.width + 2 * Self.margin, height: TrayView.open.height + 2 * Self.margin)
        super.init(contentRect: CGRect(x: place.x - Self.margin, y: place.y + Self.margin - size.height, width: size.width, height: size.height), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        (backgroundColor, isOpaque, hasShadow) = (.clear, false, true)
        (hidesOnDeactivate, isReleasedWhenClosed, animationBehavior) = (false, false, .none)
        isMovableByWindowBackground = true
        title = "Tray"
        let host = TrayHost(rootView: TrayFrame(store: store, face: face, send: send))
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: size)
        host.registerForDraggedTypes(ShelfStore.acceptedTypes)
        (host.store, host.face) = (store, face)
        contentView = host
        moves = NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: self, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { self.onMove(CGPoint(x: self.frame.minX + Self.margin, y: self.frame.maxY - Self.margin)) } }
        }
    }

    isolated deinit { if let moves { NotificationCenter.default.removeObserver(moves) } }

    override var canBecomeKey: Bool { false }
}

private struct TrayFrame: View {
    let store: TrayStore
    let face: TrayFace
    let send: (AppAction) -> Void

    var body: some View {
        TrayView(store: store, isTargeted: face.isTargeted, isHere: face.isHere, send: send)
            .frame(width: TrayView.open.width, height: TrayView.open.height, alignment: .topLeading)
            .padding(TrayPanel.margin)
    }
}

/// Takes drops for the shelf and the tray at once.
private final class TrayHost: NSHostingView<TrayFrame> {
    weak var store: TrayStore?
    weak var face: TrayFace?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func follow(_ drag: any NSDraggingInfo) -> NSDragOperation {
        let isOwn = drag.draggingSource is TrayHandleView, canTake = !isOwn && (ShelfStore.isOwn(drag) || store?.shelf.canTake == true)
        face?.isTargeted = canTake
        return canTake ? [.copy, .generic, .link].first { drag.draggingSourceOperationMask.contains($0) } ?? [] : []
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { follow(sender) }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { follow(sender) }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { face?.isTargeted = false }
    override func draggingEnded(_ sender: any NSDraggingInfo) { face?.isTargeted = false }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        face?.isTargeted = false
        guard let store else { return false }
        if ShelfStore.isOwn(sender) {
            store.add(Array(store.shelf.group(with: store.shelf.dragged ?? UUID())))
            return true
        }
        let pieces = ShelfDrop.pieces(on: sender.draggingPasteboard)
        guard !pieces.isEmpty else { return false }
        store.shelf.take(pieces) { [weak store] in store?.add($0) }
        return true
    }
}
