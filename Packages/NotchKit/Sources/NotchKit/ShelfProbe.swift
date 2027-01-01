#if DEBUG
import AppKit
import Core
import Shelf

/// Stands in for a drag from another app. The content is real, on a pasteboard of its own.
@MainActor
private final class ProbeDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    var draggingLocation: NSPoint
    let draggingDestinationWindow: NSWindow?
    let draggingSourceOperationMask: NSDragOperation = [.copy, .link, .generic, .move]
    var draggedImageLocation: NSPoint { draggingLocation }
    let draggedImage: NSImage? = nil
    let draggingSource: Any? = nil
    let draggingSequenceNumber = 1
    var draggingFormation = NSDraggingFormation.default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 0
    let springLoadingHighlight = NSSpringLoadingHighlight.none

    init(_ objects: [any NSPasteboardWriting], at point: CGPoint, in window: NSWindow) {
        draggingPasteboard = NSPasteboard(name: .init("notch-probe-\(UUID().uuidString)"))
        draggingPasteboard.clearContents()
        draggingPasteboard.writeObjects(objects)
        (draggingLocation, draggingDestinationWindow) = (point, window)
    }

    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}

extension NotchCoordinator {
    /// Drops, clicks, previews and removes, with files in `folder` as the user's files.
    public func runShelfProbe(write: @escaping (String) -> Void, folder: URL) async {
        func check(_ name: String, _ ok: Bool) { write("\(ok ? "PASS" : "FAIL") \(name)") }
        func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        func wait(_ done: () -> Bool) async -> Bool {
            for _ in 0..<150 where !done() { await pause(0.02) }
            return done()
        }
        await pause(1.5)
        guard let target = panels.values.first(where: { $0.anchor.kind == .notch }) ?? panels.values.first else { return write("FAIL no panel") }
        let (anchor, panel, tracking) = (target.anchor, target.panel, target.tracking)
        func away() { target.simulatedPointer = CGPoint(x: anchor.closed.midX, y: anchor.closed.minY - 600); target.refreshPointer() }
        func inWindow(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x - panel.frame.minX, y: point.y - panel.frame.minY) }
        func send(_ type: NSEvent.EventType, _ point: CGPoint) {
            guard let event = NSEvent.mouseEvent(with: type, location: inWindow(point), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
            panel.sendEvent(event)
        }
        away()
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier

        let page = folder.appending(path: "Meeting notes.txt"), picture = folder.appending(path: "Holiday photo.png"), box = folder.appending(path: "Invoices")
        do {
            try FileManager.default.createDirectory(at: box, withIntermediateDirectories: true)
            try Data(String(repeating: "Notes for the meeting on Monday.\n", count: 30).utf8).write(to: page)
            let image = NSImage(size: CGSize(width: 300, height: 200), flipped: false) { rect in NSGradient(starting: .systemOrange, ending: .systemPurple)?.draw(in: rect, angle: 60); return true }
            let bitmap = image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:])
            try (bitmap ?? Data()).write(to: picture)
        } catch { return write("FAIL no test files") }

        let drag = ProbeDrag([page as NSURL, picture as NSURL, box as NSURL, URL(string: "https://example.com/read-later")! as NSURL, "Call the plumber on Tuesday" as NSString],
                             at: inWindow(CGPoint(x: anchor.closed.midX, y: anchor.closed.midY)), in: panel)
        check("a drag at the notch is offered a copy", tracking.draggingEntered(drag) == .copy)
        check("it opens the panel", target.controller.state == .dropTarget)
        await pause(0.8)
        write("SHOT drop zone")
        await pause(0.7)
        var square = NotchLayout.airDropRect(anchor)
        drag.draggingLocation = inWindow(CGPoint(x: square.midX, y: square.midY))
        check("the AirDrop square takes the drag", tracking.draggingUpdated(drag) == .copy && target.controller.dropSpot == .airDrop)
        await pause(0.4)
        write("SHOT over AirDrop")
        await pause(0.7)
        drag.draggingLocation = inWindow(CGPoint(x: anchor.closed.midX, y: anchor.closed.minY - 500))
        check("moving away ends it", tracking.draggingUpdated(drag) == [] && target.controller.state == .expanded && tabs.selected == .music)
        drag.draggingLocation = inWindow(CGPoint(x: anchor.closed.midX, y: anchor.closed.midY))
        _ = tracking.draggingUpdated(drag)
        check("coming back opens it again", target.controller.state == .dropTarget)
        target.simulatedPointer = CGPoint(x: anchor.closed.midX, y: anchor.closed.midY)
        check("the drop is taken, and the files stay in view", tracking.performDragOperation(drag) && tabs.selected == .files)
        check("AirDrop accepts files here", NSSharingService(named: .sendViaAirDrop)?.canPerform(withItems: [page]) == true)
        check("all five items arrive", await wait { shelf.count == 5 })
        await pause(1.2)
        check("the panel stays open under the pointer", target.controller.state == .expanded)
        write("SHOT shelf")
        await pause(0.7)
        // With items on it the tab is higher.
        square = NotchLayout.airDropRect(anchor, extra: ShelfView.extra(shelf))

        let second = ProbeDrag([page as NSURL], at: inWindow(CGPoint(x: square.minX - 180, y: square.midY)), in: panel)
        _ = tracking.draggingEntered(second)
        await pause(0.7)
        check("a gap opens for one more item", target.controller.dropSpot == .shelf && target.controller.dragPoint != nil)
        write("SHOT making room")
        await pause(0.7)
        tracking.draggingExited(second)
        check("it closes when the drag leaves", target.controller.dropSpot == nil && target.controller.dragPoint == nil && target.controller.state == .expanded)
        await pause(0.7)

        // A frame over the shelf. Places count from the top left of the files tab.
        let files = NotchLayout.filesRect(anchor, extra: ShelfView.extra(shelf)), names = shelf.probeNames
        // Counted from the top of the items.
        func spot(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: files.minX + x, y: files.maxY - ShelfView.top(shelf) - y) }
        let shelfWidth = files.width - ShelfView.airDropWidth - ShelfView.gap
        send(.leftMouseDown, spot(81, 40))
        for step in 1...10 { send(.leftMouseDragged, spot(81 + CGFloat(step) * 11, 40 + CGFloat(step))); await pause(0.02) }
        check("a frame that starts between two items selects what it covers", shelf.probeSelectedNames == Array(names[1...2]))
        write("SHOT frame")
        await pause(0.7)
        send(.leftMouseUp, spot(191, 50))
        await pause(0.3)
        check("they stay selected after letting go", shelf.probeSelectedNames == Array(names[1...2]))
        send(.leftMouseDown, spot(3, 5))
        send(.leftMouseDragged, spot(30, 30))
        check("a new frame starts afresh", shelf.probeSelectedNames == [names[0]])
        send(.leftMouseDragged, spot(shelfWidth + 60, 60))
        check("the shelf scrolls to the items at the end", await wait { shelf.selectionCount == 5 })
        await pause(0.5)
        write("SHOT frame at the end")
        await pause(0.7)
        send(.leftMouseUp, spot(shelfWidth + 60, 60))
        await pause(0.3)
        check("all are selected, and the panel is open", shelf.selectionCount == 5 && target.controller.state == .expanded)
        send(.leftMouseDown, spot(shelfWidth - 3, 50))
        send(.leftMouseUp, spot(shelfWidth - 3, 50))
        check("a click on the empty shelf selects nothing", shelf.selectionCount == 0)
        // Back to the start, and let go below the panel.
        let below = CGPoint(x: files.minX - 40, y: files.minY - 60)
        send(.leftMouseDown, spot(shelfWidth - 3, 50))
        send(.leftMouseDragged, below)
        await pause(1)
        target.simulatedPointer = below
        target.refreshPointer()
        send(.leftMouseUp, below)
        await pause(1)
        check("letting go outside keeps panel and selection for a moment", target.controller.state == .expanded && shelf.selectionCount == 5)
        target.simulatedPointer = CGPoint(x: anchor.closed.midX, y: anchor.closed.midY)
        target.refreshPointer()
        await pause(1.2)
        check("coming back keeps them", target.controller.state == .expanded && shelf.selectionCount == 5)

        // Middle of the first tile.
        let tile = spot(8 + 36, 49)
        send(.leftMouseDown, tile)
        send(.leftMouseUp, tile)
        await pause(0.3)
        check("a click selects one item", shelf.selectionCount == 1)
        check("the shelf listens to the keyboard, the panel does not", shelfActions.isListening && !panel.isKeyWindow)
        let nowFront = NSWorkspace.shared.frontmostApplication
        write("INFO app active \(NSApp.isActive), in front \(nowFront?.localizedName ?? "none"), at the start \(front.flatMap { NSRunningApplication(processIdentifier: $0)?.localizedName } ?? "none")")
        // macOS calls our app active while the shelf has the keyboard, but the other app keeps its place and the menu bar.
        let us = ProcessInfo.processInfo.processIdentifier
        check("the app in use stays in front", nowFront?.processIdentifier != us && NSWorkspace.shared.menuBarOwningApplication?.processIdentifier != us)
        write("SHOT selected")
        await pause(0.7)
        shelfActions.pressSpace()
        check("Space opens Quick Look", await wait { shelfActions.isPreviewVisible })
        await pause(0.8)
        write("INFO Quick Look: \(shelfActions.previewState)")
        shelfActions.pressSpace()
        check("Space closes it", await wait { !shelfActions.isPreviewVisible })

        try? FileManager.default.removeItem(at: box)
        shelf.refresh()
        await pause(0.6)
        write("SHOT missing original")
        await pause(0.7)
        away()
        check("leaving closes the panel", await wait { target.controller.state != .expanded })
        await pause(0.3)
        check("the keyboard is given back", !shelfActions.isListening && NSApp.keyWindow == nil && !NSApp.isActive)
        check("the items stay", shelf.count == 5)
        shelf.removeAll()
        await pause(0.3)
        check("removing leaves the originals", shelf.count == 0 && FileManager.default.fileExists(atPath: page.path) && FileManager.default.fileExists(atPath: picture.path))
        write("DONE")
    }
}
#endif
