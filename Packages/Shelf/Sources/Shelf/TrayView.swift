import AppKit
import Core
import DesignSystem
import SwiftUI

/// A small piece of the panel that lies on the desktop: a pile of files to take along, and a place to put more.
struct TrayView: View {
    let store: TrayStore
    let isTargeted: Bool
    /// False for the moment before it has come in, and again when it leaves.
    let isHere: Bool
    let send: (AppAction) -> Void

    static let closed = CGSize(width: 176, height: 184), open = CGSize(width: 264, height: 262)
    static let radius: CGFloat = 28

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let items = store.items, size = store.isExpanded ? Self.open : Self.closed
        VStack(spacing: 0) {
            head(items)
            if store.isExpanded { list(items).transition(passing(1.25)) } else { pile(items).transition(passing(0.7)) }
        }
        .frame(width: size.width, height: size.height)
        .deskGlass(radius: Self.radius)
        .overlay {
            RoundedRectangle(cornerRadius: Self.radius, style: .continuous).strokeBorder(Palette.signalLight.color, lineWidth: 1.5).opacity(isTargeted ? 1 : 0).allowsHitTesting(false)
        }
        .scaleEffect(reduceMotion || isHere ? 1 : 0.55, anchor: .top)
        .blur(radius: reduceMotion || isHere ? 0 : 12)
        .opacity(isHere ? 1 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(reduceMotion ? Motion.crossFade : Motion.morph.animation, value: store.isExpanded)
        .animation(reduceMotion ? Motion.crossFade : Motion.land.animation, value: isHere)
        .animation(reduceMotion ? Motion.crossFade : Motion.land.animation, value: items.map(\.id))
        .animation(Motion.snappy.animation, value: isTargeted)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tray")
    }

    private func passing(_ scale: CGFloat) -> AnyTransition { reduceMotion ? .opacity : .scale(scale: scale).combined(with: .opacity) }

    private func head(_ items: [ShelfItem]) -> some View {
        HStack {
            button("xmark", "Close the tray") { send(.tray(.close)) }
            Spacer()
            // To move the window by, which works everywhere beside the files.
            Capsule().fill(Palette.text.color.opacity(0.28)).frame(width: 42, height: 4).padding(.bottom, 16).accessibilityHidden(true)
            Spacer()
            button(store.isExpanded ? "chevron.up" : "chevron.down", store.isExpanded ? "Show the pile" : "Show each file") { send(.tray(.expand(!store.isExpanded))) }
                .opacity(items.count > 1 ? 1 : 0)
                .disabled(items.count < 2)
        }
        .padding(.horizontal, 10)
        .frame(height: 44)
    }

    private func button(_ symbol: String, _ label: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: symbol).font(.system(size: 10, weight: .bold)).contentTransition(.symbolEffect(.replace)) }
            .buttonStyle(PillStyle(width: 26, height: 26))
            .help(label)
            .accessibilityLabel(label)
    }

    private func pile(_ items: [ShelfItem]) -> some View {
        VStack(spacing: 10) {
            ZStack {
                // The newest on top, the others fanned out behind it.
                ForEach(Array(items.prefix(3).enumerated().reversed()), id: \.element.id) { index, item in
                    TrayPicture(item: item, shelf: store.shelf, side: 74)
                        .shadow(color: .black.opacity(0.4), radius: 6, y: 3)
                        .rotationEffect(.degrees(reduceMotion ? 0 : [0, -9, 8][index]))
                        .offset(x: CGFloat([0, -14, 14][index]), y: CGFloat([0, 2, 3][index]))
                        .transition(reduceMotion ? .opacity : .offset(y: -60).combined(with: .opacity))
                }
            }
            .frame(height: 82)
            // Gives way a little under what lands on it.
            .keyframeAnimator(initialValue: 1, trigger: reduceMotion ? 0 : store.landings) { view, scale in view.scaleEffect(scale) } keyframes: { _ in
                SpringKeyframe(0.9, duration: 0.12)
                SpringKeyframe(1, duration: 0.4, spring: .init(response: 0.35, dampingRatio: 0.5))
            }
            .overlay(alignment: .topTrailing) {
                Text("\(items.count)")
                    .font(.system(size: 11, weight: .bold).monospacedDigit())
                    .contentTransition(.numericText(value: Double(items.count)))
                    .padding(.horizontal, 6)
                    .frame(minWidth: 20, minHeight: 20)
                    .background(Palette.signal.color, in: .capsule)
                    .offset(x: 12, y: -4)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity)
            .overlay { TrayHandle(items: items, shelf: store.shelf, send: send) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(items.count == 1 ? items[0].name : "\(items.count) files")
            Button { send(items.count > 1 ? .tray(.expand(true)) : .shelf(.preview(items.map(\.id)))) } label: {
                HStack(spacing: 4) {
                    Text(items.count == 1 ? items[0].name : "\(items.count) files").truncationMode(.middle).contentTransition(.opacity)
                    Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).ink(0.7)
                }
                .frame(maxWidth: 120)
            }
            .buttonStyle(PillStyle(height: 28))
            .padding(.top, 2)
        }
    }

    private func list(_ items: [ShelfItem]) -> some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 8) {
                ForEach(items) { item in
                    VStack(spacing: 5) {
                        TrayPicture(item: item, shelf: store.shelf, side: 54).frame(height: 56, alignment: .bottom)
                        Text(item.name).font(.system(size: 9.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    }
                    .frame(maxWidth: .infinity)
                    .overlay { TrayHandle(items: [item], shelf: store.shelf, send: send) }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(item.name)
                    .accessibilityAction(named: "Take out of the tray") { send(.tray(.remove(item.id))) }
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 14)
        }
        .scrollIndicators(.never)
    }
}

private struct TrayPicture: View {
    let item: ShelfItem
    let shelf: ShelfStore
    let side: CGFloat

    var body: some View {
        Group {
            if shelf.isFolder(item) { FolderPicture(isOpen: false).frame(width: side * 0.9) } else if item.isLink {
                Image(systemName: "link").font(.system(size: side * 0.36, weight: .medium)).frame(width: side * 0.8, height: side * 0.8).background(Palette.signal.color, in: .rect(cornerRadius: side * 0.18, style: .continuous))
            } else if let image = shelf.thumbnails[item.id] {
                Image(decorative: image, scale: 2).resizable().scaledToFit().clipShape(.rect(cornerRadius: 6, style: .continuous))
            } else { Image(nsImage: ShelfHandleView.icon(for: item)).resizable().scaledToFit() }
        }
        .frame(maxWidth: side, maxHeight: side)
    }
}

/// Dragging out of the tray. What another app has taken is delivered, and leaves the tray.
private struct TrayHandle: NSViewRepresentable {
    let items: [ShelfItem]
    let shelf: ShelfStore
    let send: (AppAction) -> Void

    func makeNSView(context: Context) -> TrayHandleView { TrayHandleView() }
    func updateNSView(_ view: TrayHandleView, context: Context) { (view.items, view.shelf, view.send) = (items, shelf, send) }
}

final class TrayHandleView: NSView, NSDraggingSource, NSMenuDelegate {
    var items: [ShelfItem] = []
    weak var shelf: ShelfStore?
    var send: (AppAction) -> Void = { _ in }
    private var pressed: NSEvent?

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { pressed = event }

    override func mouseUp(with event: NSEvent) {
        pressed = nil
        if event.clickCount == 2 { send(.shelf(.open(items.map(\.id)))) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = pressed, let shelf, RubberBand.isDrag(from: start, to: event) else { return }
        pressed = nil
        let dragged = ShelfHandleView.draggingItems(shelf.found(items.map(\.id)), thumbnails: shelf.thumbnails, around: bounds)
        guard !dragged.isEmpty else { return }
        let session = beginDraggingSession(with: dragged, event: start, source: self)
        (session.animatesToStartingPositionsOnCancelOrFail, session.draggingFormation) = (true, .stack)
    }

    /// As on the shelf: copies only, so that no app moves or deletes an original.
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { context == .outsideApplication ? .copy : [] }
    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        guard !operation.isEmpty else { return }
        for item in items { send(.tray(.remove(item.id))) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let shelf else { return nil }
        let menu = ShelfHandleView.menu(for: items.map(\.id), in: shelf, send: send)
        if items.count == 1, let id = items.first?.id {
            menu.addItem(ShelfMenuItem(title: "Take out of the Tray", symbol: "tray.and.arrow.up") { [send] in send(.tray(.remove(id))) })
        }
        return menu
    }
}
