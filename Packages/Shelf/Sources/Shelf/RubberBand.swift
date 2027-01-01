import AppKit
import DesignSystem
import Observation
import SwiftUI

/// Selects by dragging a frame over the shelf, as in the Finder. The frame starts anywhere but on a picture or a name.
@MainActor
@Observable
final class RubberBand {
    /// In the coordinates of the row of items, from its top left. Nil without a drag.
    private(set) var frame: CGRect?

    /// Lies behind the items and is as large as their row.
    @ObservationIgnored weak var ground: NSView?
    @ObservationIgnored private var origin = CGPoint.zero
    @ObservationIgnored private var base: Set<UUID> = []
    @ObservationIgnored private var toggles = false
    /// The pointer, in the window.
    @ObservationIgnored private var pointer = CGPoint.zero
    @ObservationIgnored private var scrolling: Task<Void, Never>?
    @ObservationIgnored private var releasing: Task<Void, Never>?
    @ObservationIgnored private var onHold: ((Bool) -> Void)?

    /// How far the pointer moves before a click becomes a drag.
    nonisolated static let threshold: CGFloat = 3
    /// The panel stays open this long when the drag ends outside it, so the selection is not lost at once.
    private static let grace = Duration.seconds(1.5)

    nonisolated static func isDrag(from start: NSEvent, to event: NSEvent) -> Bool {
        hypot(event.locationInWindow.x - start.locationInWindow.x, event.locationInWindow.y - start.locationInWindow.y) > threshold
    }

    // MARK: Rules

    /// What is selected: the items under the frame, and with Shift or Command also what was selected before. Command turns those under the frame around.
    nonisolated static func selection(under hits: Set<UUID>, base: Set<UUID>, toggles: Bool) -> Set<UUID> {
        toggles ? base.symmetricDifference(hits) : base.union(hits)
    }

    nonisolated static func hits(_ frame: CGRect, names: [(id: UUID, name: String)]) -> Set<UUID> {
        Set(names.enumerated().filter { index, item in
            let x = ShelfTile.margin + CGFloat(index) * (ShelfTile.width + ShelfTile.gap)
            return ShelfTile.solid(name: item.name).contains { $0.offsetBy(dx: x, dy: 0).intersects(frame) }
        }.map(\.element.id))
    }

    /// Points to scroll in one step when the pointer is outside what is visible. Faster further away, but never too fast to follow.
    nonisolated static func scrollStep(pointer x: CGFloat, visible: ClosedRange<CGFloat>) -> CGFloat {
        if x < visible.lowerBound { return -min(max((visible.lowerBound - x) * 0.25, 1), 10) }
        if x > visible.upperBound { return min(max((x - visible.upperBound) * 0.25, 1), 10) }
        return 0
    }

    // MARK: One drag

    func drag(from start: NSEvent, to event: NSEvent, over shelf: ShelfStore, onHold: @escaping (Bool) -> Void) {
        guard let ground else { return }
        if frame == nil {
            guard Self.isDrag(from: start, to: event) else { return }
            settle()
            origin = ground.convert(start.locationInWindow, from: nil)
            toggles = start.modifierFlags.contains(.command)
            base = toggles || start.modifierFlags.contains(.shift) ? shelf.selection : []
            self.onHold = onHold
            onHold(true)
            scrolling = Task { [weak self, weak shelf] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(16))
                    guard !Task.isCancelled, let self, let shelf else { return }
                    scroll(shelf)
                }
            }
        }
        pointer = event.locationInWindow
        update(shelf)
    }

    /// False if there was no drag, only a click.
    func end() -> Bool {
        guard frame != nil else { return false }
        scrolling?.cancel()
        scrolling = nil
        frame = nil
        let isInside = ground.map { $0.visibleRect.contains($0.convert(pointer, from: nil)) } ?? false
        guard !isInside else {
            letGo()
            return true
        }
        releasing = Task { [weak self] in
            do { try await Task.sleep(for: Self.grace) } catch { return }
            self?.letGo()
        }
        return true
    }

    /// Ends a hold that is still waiting, before something else holds the panel.
    func settle() {
        if releasing != nil { letGo() }
    }

    private func letGo() {
        releasing?.cancel()
        releasing = nil
        onHold?(false)
        onHold = nil
    }

    private func update(_ shelf: ShelfStore) {
        guard let ground else { return }
        let point = ground.convert(pointer, from: nil), area = ground.bounds
        let end = CGPoint(x: min(max(point.x, area.minX), area.maxX), y: min(max(point.y, area.minY), area.maxY))
        // At least one point wide and high, because an empty rectangle meets nothing.
        let new = CGRect(x: min(origin.x, end.x), y: min(origin.y, end.y), width: max(abs(end.x - origin.x), 1), height: max(abs(end.y - origin.y), 1))
        if new != frame { frame = new }
        let hits = Self.hits(new, names: shelf.items.map { ($0.id, $0.name) })
        shelf.select(Self.selection(under: hits, base: base, toggles: toggles))
    }

    private func scroll(_ shelf: ShelfStore) {
        guard frame != nil, let ground, let scroll = ground.enclosingScrollView, let row = scroll.documentView else { return }
        let clip = scroll.contentView, x = clip.convert(pointer, from: nil).x
        let step = Self.scrollStep(pointer: x, visible: clip.bounds.minX...clip.bounds.maxX)
        let target = min(max(clip.bounds.minX + step, row.frame.minX), max(row.frame.maxX - clip.bounds.width, row.frame.minX))
        guard step != 0, target != clip.bounds.minX else { return }
        clip.scroll(to: CGPoint(x: target, y: clip.bounds.minY))
        scroll.reflectScrolledClipView(clip)
        update(shelf)
    }
}

/// The empty part of the shelf. A click on it selects nothing, a drag selects what it covers.
struct BandGround: NSViewRepresentable {
    let band: RubberBand
    let shelf: ShelfStore
    let onHold: (Bool) -> Void
    let onClick: () -> Void

    func makeNSView(context: Context) -> BandGroundView { BandGroundView() }
    func updateNSView(_ view: BandGroundView, context: Context) {
        (view.band, view.shelf, view.onHold, view.onClick) = (band, shelf, onHold, onClick)
        band.ground = view
    }
    static func dismantleNSView(_ view: BandGroundView, coordinator: ()) {
        // The files tab is gone, and with it every reason to hold the panel open.
        if view.band?.end() == true { view.band?.settle() }
    }
}

final class BandGroundView: NSView {
    weak var band: RubberBand?
    weak var shelf: ShelfStore?
    var onHold: (Bool) -> Void = { _ in }
    var onClick: () -> Void = {}
    private var pressed: NSEvent?

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        pressed = event
        band?.settle()
        onClick()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pressed, let shelf else { return }
        band?.drag(from: pressed, to: event, over: shelf, onHold: onHold)
    }

    override func mouseUp(with event: NSEvent) {
        guard let pressed else { return }
        self.pressed = nil
        if band?.end() != true, pressed.modifierFlags.isDisjoint(with: [.command, .shift]) { shelf?.clearSelection() }
    }
}

/// The frame itself. Only this view is drawn again while the pointer moves.
struct BandFrame: View {
    let band: RubberBand
    @Environment(\.hasMoreContrast) private var hasMoreContrast

    var body: some View {
        if let frame = band.frame {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(Palette.text.color.opacity(0.14))
                .strokeBorder(Palette.text.color.opacity(Emphasis.line(0.5, isIncreased: hasMoreContrast)), lineWidth: 1)
                .frame(width: frame.width, height: frame.height)
                .offset(x: frame.minX, y: frame.minY)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
