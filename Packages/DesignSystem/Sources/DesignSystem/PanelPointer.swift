import SwiftUI

/// Where the pointer is in one panel, for everything that reacts to it there.
///
/// SwiftUI alone is not enough: it can miss that the pointer has left, and in the notch it sometimes stopped reporting
/// the pointer at all until the view was made again. So this looks by itself, 20 times a second, for as long as
/// the panel is open. While the pointer rests that is one comparison.
@MainActor
public final class PanelPointer {
    /// One part of the panel that wants to know.
    final class Area {
        /// From the top left of the panel. `visible` leaves out what a list has scrolled away.
        var origin = CGPoint.zero, visible = CGRect.zero
        var isShown = false
        var report: (CGPoint?) -> Void = { _ in }
        fileprivate var isInside = false

        fileprivate func look(at place: CGPoint?) {
            let isNowInside = isShown && place.map(visible.contains) == true
            guard isNowInside || isInside else { return }
            isInside = isNowInside
            report(isNowInside ? place.map { CGPoint(x: $0.x - origin.x, y: $0.y - origin.y) } : nil)
        }
    }

    private struct Entry { weak var area: Area? }

    private let place: () -> CGPoint?
    private var entries: [Entry] = []
    private var timer: Timer?
    private var last: CGPoint?
    private var hasChanged = true

    /// `place` is asked for the pointer from the top left of the panel, or nil while the panel does not show.
    public init(place: @escaping () -> CGPoint?) { self.place = place }

    /// The closed panel never looks, so it costs nothing.
    public var isOpen = false {
        didSet {
            guard isOpen != oldValue else { return }
            hasChanged = true
            if isOpen { start() } else {
                timer?.invalidate()
                timer = nil
                for entry in entries { entry.area?.look(at: nil) }
            }
        }
    }

    /// How many parts are known. For tests and probes.
    public var count: Int { entries.count { $0.area != nil } }
    var isWatching: Bool { timer != nil }

    /// Can be called again at any time. An area that is gone leaves by itself.
    func watch(_ area: Area) {
        hasChanged = true
        if !entries.contains(where: { $0.area === area }) { entries.append(Entry(area: area)) }
    }

    private func start() {
        let timer = Timer(timeInterval: 1.0 / 20, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        timer.tolerance = 0.015
        // Also while a button is held.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    public func look() {
        guard isOpen else { return }
        let now = place()
        guard hasChanged || now != last else { return }
        entries.removeAll { $0.area == nil }
        (last, hasChanged) = (now, false)
        for entry in entries { entry.area?.look(at: now) }
    }
}

extension EnvironmentValues {
    /// nil outside the notch, for example in the settings. There SwiftUI has to do.
    @Entry public var panelPointer: PanelPointer?
}

/// Tells where the pointer is inside a view, and nil once it has left.
public struct PointerPlace: ViewModifier {
    private let report: (CGPoint?) -> Void
    @State private var area = PanelPointer.Area()
    @Environment(\.panelPointer) private var pointer

    private struct Frame: Equatable, Sendable { var origin: CGPoint, visible: CGRect }

    public init(report: @escaping (CGPoint?) -> Void) { self.report = report }

    public func body(content: Content) -> some View {
        // The newest one, because it may have caught values of the view.
        let _ = area.report = report
        content
            .onGeometryChange(for: Frame.self) { proxy in
                let frame = proxy.frame(in: .global)
                let list = proxy.bounds(of: .scrollView)?.offsetBy(dx: frame.minX, dy: frame.minY)
                return Frame(origin: frame.origin, visible: list.map(frame.intersection) ?? frame)
            } action: { frame in
                (area.origin, area.visible) = (frame.origin, frame.visible)
                pointer?.watch(area)
            }
            .onContinuousHover { phase in
                if let pointer {
                    // Only the moment counts. Where the pointer is, the panel knows better.
                    area.isShown = true
                    pointer.watch(area)
                    pointer.look()
                } else if case .active(let place) = phase { report(place) } else { report(nil) }
            }
            .onAppear {
                area.isShown = true
                pointer?.watch(area)
            }
            .onDisappear {
                area.isShown = false
                report(nil)
            }
    }
}

extension View {
    /// Like `onHover`, but dependable in the notch.
    public func onPointer(_ act: @escaping (Bool) -> Void) -> some View { modifier(PointerChange(act: act)) }
}

private struct PointerChange: ViewModifier {
    let act: (Bool) -> Void
    @State private var isInside = false

    func body(content: Content) -> some View {
        content
            .modifier(PointerPlace { place in if isInside != (place != nil) { isInside = place != nil } })
            .onChange(of: isInside) { act(isInside) }
    }
}
