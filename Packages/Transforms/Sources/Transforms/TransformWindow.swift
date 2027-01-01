import AppKit
import Core
import DesignSystem
import Observation
import SwiftUI

/// The window hangs below the notch. It takes the keyboard for names, and lets the app in use stay in front.
@MainActor
public final class TransformWindow {
    private let store: TransformStore
    private var panel: TransformPanel?
    private var leaving: Task<Void, Never>?

    public init(store: TransformStore) { self.store = store }

    public func perform(_ command: TransformCommand) {
        switch command {
        case .open(let ids, let kind): open(ids, kind)
        case .now(let ids, let kind): store.now(ids, kind)
        case .close: close()
        }
    }

    private func open(_ ids: [UUID], _ kind: TransformKind?) {
        guard !ids.isEmpty else { return }
        leaving?.cancel()
        leaving = nil
        store.open(ids, kind)
        if panel == nil {
            let new = TransformPanel(store: store) { [weak self] in self?.close() }
            panel = new
            new.place(on: NSScreen.main ?? NSScreen.screens.first)
        }
        panel?.makeKeyAndOrderFront(nil)
        panel?.face.isHere = true
    }

    public func close() {
        guard let panel, leaving == nil else { return }
        panel.face.isHere = false
        leaving = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(380)) } catch { return }
            guard let self else { return }
            self.panel?.orderOut(nil)
            self.panel = nil
            leaving = nil
            store.close()
        }
    }

    public var isOpen: Bool { panel != nil && leaving == nil }

    #if DEBUG
    // For the probe only.
    public var window: NSWindow? { panel }
    public var probeState: String {
        switch store.phase {
        case .choosing: "choosing \(store.kind.rawValue), \(store.fitting.count) files, \(store.ready.map { "\($0.reduce(0) { $0 + $1.before }) to \($0.reduce(0) { $0 + $1.after }) bytes" } ?? (store.isPreparing ? "measuring" : "not measured"))"
        case .working(let part): "working \(part)"
        case .done(let outcomes, _): "done " + outcomes.map { if case .made(let url) = $0.state { url.lastPathComponent } else { "\($0.state)" } }.joined(separator: ", ")
        }
    }
    public func probeKind(_ kind: TransformKind) { store.kind = kind }
    public func probeStart() { store.start() }
    public func probeQuality(_ quality: Double) { store.options.quality = quality }
    #endif
}

@MainActor
@Observable
final class TransformFace { var isHere = false }

private final class TransformPanel: NSPanel {
    static let margin: CGFloat = 30
    let face = TransformFace()
    private let close: () -> Void

    init(store: TransformStore, close: @escaping () -> Void) {
        self.close = close
        let size = CGSize(width: TransformView.size.width + 2 * Self.margin, height: TransformView.size.height + 2 * Self.margin)
        super.init(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        (backgroundColor, isOpaque, hasShadow) = (.clear, false, true)
        (hidesOnDeactivate, isReleasedWhenClosed, animationBehavior) = (false, false, .none)
        isMovableByWindowBackground = true
        title = "Transform"
        let host = NSHostingView(rootView: TransformView(store: store, face: face, close: close).padding(Self.margin))
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: size)
        contentView = host
    }

    func place(on screen: NSScreen?) {
        guard let screen else { return }
        let area = screen.visibleFrame
        setFrameOrigin(CGPoint(x: screen.frame.midX - frame.width / 2, y: max(area.maxY - frame.height - 10, area.minY)))
    }

    override var canBecomeKey: Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "w" {
            close()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) { close() }
}
