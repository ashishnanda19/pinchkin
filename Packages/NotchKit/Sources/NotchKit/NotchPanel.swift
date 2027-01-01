import AppKit
import Shelf
import SwiftUI

/// A transparent panel over the notch. It takes the keyboard only when the user opens it from the menu.
final class NotchPanel: NSPanel {
    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 4)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        // VoiceOver reads it.
        title = String(localized: "Notch panel")
        // The app is never the active one while the panel is in use.
        allowsToolTipsWhenApplicationIsInactive = true
    }

    var takesKeys = false
    /// Escape was pressed.
    var onEscape: (() -> Void)?
    /// A key that no control has used. Returns false if it means nothing here.
    var onKey: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool { takesKeys }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        // Before the controls, so Escape always closes the panel.
        if takesKeys, event.type == .keyDown, event.charactersIgnoringModifiers == "\u{1B}" { onEscape?() } else { super.sendEvent(event) }
    }

    override func keyDown(with event: NSEvent) {
        // Other keys do nothing here, without a warning sound.
        _ = onKey?(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // The app has no Edit menu that would do this for a text field.
        if takesKeys, firstResponder is NSText, event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
           let act = ["x": #selector(NSText.cut(_:)), "c": #selector(NSText.copy(_:)), "v": #selector(NSText.paste(_:)), "a": #selector(NSResponder.selectAll(_:)), "z": Selector(("undo:"))][event.charactersIgnoringModifiers ?? ""],
           NSApp.sendAction(act, to: nil, from: self) { return true }
        if takesKeys, event.modifierFlags.contains(.command), onKey?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    /// AppKit pushes windows below the menu bar; this one belongs over it.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Buttons must work on the first click, because the panel is never the key window.
final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    /// SwiftUI tracks the pointer over the whole transparent canvas, so with the panel closed every mouse
    /// movement near the notch would wake the app. Only the open panel has controls that need it.
    var tracksPointer = false {
        didSet { if tracksPointer != oldValue { updateTrackingAreas() } }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if !tracksPointer { trackingAreas.forEach(removeTrackingArea) }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Reports whether the pointer, or a drag from another app, is over the visible part of the panel.
final class PointerTrackingView: NSView {
    var onPointer: ((Bool) -> Void)?
    /// A drag from another app has come in or gone away.
    var onDrag: ((Bool) -> Void)?
    /// Where a drop would land, or nil without a drag.
    var onSpot: ((ShelfDropSpot?) -> Void)?
    /// The place of the drag in this view, or nil without one.
    var onDragPoint: ((CGPoint?) -> Void)?
    var canDrop: (ShelfDropSpot) -> Bool = { _ in false }
    /// Returns false when there was nothing to take.
    var onDrop: ((NSPasteboard, ShelfDropSpot) -> Bool)?
    var airDropRect = CGRect.zero
    private var isDragInside = false
    private var spot: ShelfDropSpot? {
        didSet {
            if spot != oldValue { onSpot?(spot) }
            if spot == nil, oldValue != nil { onDragPoint?(nil) }
        }
    }
    var activeRect = CGRect.zero {
        didSet { if activeRect != oldValue { updateTrackingAreas() } }
    }
    private var area: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let new = NSTrackingArea(rect: activeRect, options: [.mouseEnteredAndExited, .activeAlways], owner: self)
        addTrackingArea(new)
        area = new
    }

    // MARK: Drops

    private func follow(_ drag: any NSDraggingInfo) -> NSDragOperation {
        let point = convert(drag.draggingLocation, from: nil)
        let isInside = activeRect.insetBy(dx: -4, dy: -4).contains(point)
        let isOverAirDrop = isInside && airDropRect.contains(point)
        if ShelfStore.isOwn(drag) {
            // Shelf items are already here. They can only be dropped on AirDrop.
            spot = isOverAirDrop ? .airDrop : nil
            if isOverAirDrop { onDragPoint?(point) }
            return isOverAirDrop ? .copy : []
        }
        setDragInside(isInside)
        spot = isInside ? (isOverAirDrop ? .airDrop : .shelf) : nil
        if spot != nil { onDragPoint?(point) }
        guard let spot, canDrop(spot) else { return [] }
        // Copying is preferred: the other app then keeps its original.
        return [.copy, .generic, .link].first { drag.draggingSourceOperationMask.contains($0) } ?? []
    }

    private func setDragInside(_ isInside: Bool) {
        guard isInside != isDragInside else { return }
        isDragInside = isInside
        onDrag?(isInside)
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { follow(sender) }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { follow(sender) }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { endDrag() }
    /// Also comes after a cancelled drag, which may not send an exit.
    override func draggingEnded(_ sender: any NSDraggingInfo) { endDrag() }

    private func endDrag() {
        spot = nil
        setDragInside(false)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard let spot, let onDrop else { return false }
        self.spot = nil
        isDragInside = false
        return onDrop(sender.draggingPasteboard, spot)
    }

    override func mouseEntered(with event: NSEvent) { onPointer?(true) }
    override func mouseExited(with event: NSEvent) { onPointer?(false) }
}
