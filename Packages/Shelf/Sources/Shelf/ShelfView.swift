import AppKit
import Core
import DesignSystem
import SwiftUI

/// Where a drag over the panel would land.
public enum ShelfDropSpot: Equatable, Sendable {
    case airDrop, shelf
}

/// The files tab of the open panel: items standing on a shelf, and AirDrop beside them.
public struct ShelfView: View {
    let shelf: ShelfStore
    /// Set while a drag is over the panel.
    let target: ShelfDropSpot?
    /// Where the drag is, from the top left of this view.
    let dragPoint: CGPoint?
    let send: (AppAction) -> Void
    let onHold: (Bool) -> Void
    let onClick: () -> Void
    /// The name of an item is being typed, or no longer.
    let onKeys: (Bool) -> Void

    /// How much higher the tab is with items on it: details below the names, and a row above and below.
    public nonisolated static let extra = ShelfTile.height - 98 + ShelfHead.height + ShelfFoot.height + 2 * rowGap
    nonisolated static let rowGap: CGFloat = 6
    /// Distance of the items from the top of the tab.
    public static func top(_ shelf: ShelfStore) -> CGFloat { shelf.items.isEmpty ? 0 : ShelfHead.height + rowGap }
    public static func extra(_ shelf: ShelfStore) -> CGFloat { shelf.items.isEmpty ? 0 : extra }

    public nonisolated static let airDropWidth: CGFloat = 98
    public nonisolated static let gap: CGFloat = 6
    static let radius: CGFloat = 20
    /// Distance of the shelf board from the top.
    static let ledge: CGFloat = 70

    @State private var hovering = false
    @State private var band = RubberBand()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.hasMoreContrast) private var hasMoreContrast

    public init(shelf: ShelfStore, target: ShelfDropSpot?, dragPoint: CGPoint?, send: @escaping (AppAction) -> Void, onHold: @escaping (Bool) -> Void, onClick: @escaping () -> Void, onKeys: @escaping (Bool) -> Void) {
        (self.shelf, self.target, self.dragPoint) = (shelf, target, dragPoint)
        (self.send, self.onHold, self.onClick, self.onKeys) = (send, onHold, onClick, onKeys)
    }

    public var body: some View {
        VStack(spacing: Self.rowGap) {
            if !shelf.items.isEmpty { ShelfHead(shelf: shelf, send: send).transition(row(from: -10)) }
            HStack(spacing: Self.gap) {
                stand
                AirDropTarget(ids: shelf.toShare, launches: shelf.launches, isTargeted: target == .airDrop, dragPoint: dragPoint, send: send)
                    .frame(width: Self.airDropWidth)
            }
            if !shelf.items.isEmpty { ShelfFoot(shelf: shelf, send: send, onHold: onHold, onKeys: onKeys).transition(row(from: 10)) }
        }
        .animation(reduceMotion ? Motion.crossFade : Motion.morph.animation, value: shelf.items.isEmpty)
        .coordinateSpace(.named(FilesSpace.name))
    }

    private func row(from offset: CGFloat) -> AnyTransition { reduceMotion ? .opacity : .offset(y: offset).combined(with: .opacity) }

    private var isTargeted: Bool { target == .shelf }
    /// A gap opens where the new item will stand.
    private var showsSlot: Bool { isTargeted && !shelf.items.isEmpty && !shelf.isFull }

    private var stand: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        return ZStack(alignment: .topLeading) {
            shape.fill(Palette.notch.color.opacity(0.62))
            Ledge(isLit: isTargeted)
            if let message {
                HStack(spacing: 22) {
                    ShelfFolder(isOpen: isTargeted, isLifted: hovering)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(message)
                            .font(.system(size: 14, weight: .semibold))
                            .contentTransition(.opacity)
                        if shelf.isEmpty, !isTargeted {
                            Text("Files, photos, links or text")
                                .font(.system(size: 11))
                                .ink(0.7)
                            if shelf.offersArrivals {
                                Button("Catch AirDrop files too") { send(.setCatchesAirDrop(true)) }
                                    .buttonStyle(PillStyle())
                                    .help("What others send you by AirDrop lands in a tray on your desktop. macOS asks once for the Downloads folder")
                                    .padding(.top, 4)
                            }
                        }
                    }
                }
                .padding(.leading, 26)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .transition(.opacity)
            } else {
                items.transition(.opacity)
            }
        }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(isTargeted ? Palette.signalLight.color : Palette.text.color.opacity(hasMoreContrast ? 0.7 : 0), lineWidth: isTargeted ? 1.5 : 1)
        }
        .animation(reduceMotion ? Motion.crossFade : Motion.land.animation, value: isTargeted)
        .animation(reduceMotion ? Motion.crossFade : Motion.land.animation, value: hovering)
        .animation(Motion.crossFade, value: message)
        .onPointer { hovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("File shelf")
        .onChange(of: shelf.notice) { if let notice = shelf.notice { AccessibilityNotification.Announcement(notice).post() } }
    }

    private var items: some View {
        GeometryReader { space in
            ScrollView(.horizontal) {
                HStack(spacing: ShelfTile.gap) {
                    if showsSlot {
                        Slot().transition(reduceMotion ? .opacity : .scale(scale: 0.3, anchor: .bottom).combined(with: .opacity))
                    }
                    ForEach(shelf.items) { item in
                        ShelfTile(item: item, shelf: shelf, band: band, send: send, onHold: onHold, onClick: onClick)
                            .transition(reduceMotion ? .opacity : .asymmetric(insertion: .modifier(active: Falling(progress: 0), identity: Falling(progress: 1)),
                                                                             removal: .modifier(active: Tipping(progress: 1), identity: Tipping(progress: 0))))
                    }
                }
                .padding(.horizontal, ShelfTile.margin)
                .animation(reduceMotion ? Motion.crossFade : Motion.land.animation, value: shelf.items.map(\.id))
                .animation(reduceMotion ? Motion.crossFade : Motion.land.animation, value: showsSlot)
                // The empty part beside the items belongs to the row too, so a frame can start there.
                .frame(minWidth: space.size.width, minHeight: space.size.height, alignment: .topLeading)
                .background { BandGround(band: band, shelf: shelf, onHold: onHold, onClick: onClick) }
                .overlay(alignment: .topLeading) { BandFrame(band: band) }
            }
            .scrollIndicators(.never)
        }
        .mask {
            // More items fade out at the edge instead of being cut.
            HStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 22)
            }
        }
    }

    private var message: String? {
        // With items on the shelf the row below them says it.
        if shelf.items.isEmpty, let notice = shelf.notice { return notice }
        if isTargeted, shelf.isFull { return "The shelf is full (\(ShelfRules.limit) items)" }
        guard shelf.items.isEmpty else { return nil }
        if isTargeted { return "Let go to keep it" }
        return shelf.isEmpty ? "Keep things at hand" : "Adding…"
    }
}

/// A removed item tips over the edge.
private struct Tipping: ViewModifier {
    let progress: Double

    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(16 * progress), anchor: .bottomTrailing)
            .offset(y: 46 * progress)
            .opacity(1 - progress)
    }
}

/// A new item drops onto the shelf and settles.
private struct Falling: ViewModifier {
    let progress: Double

    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(-9 * (1 - progress)), anchor: .bottom)
            .offset(y: -44 * (1 - progress))
            .opacity(progress)
    }
}

/// The board that the items stand on. At rest only a soft band of light without ends; its edge shows while something is dragged over it.
private struct Ledge: View {
    let isLit: Bool
    @Environment(\.hasMoreContrast) private var hasMoreContrast

    var body: some View {
        let hasEdge = isLit || hasMoreContrast
        VStack(spacing: 0) {
            Rectangle().fill(isLit ? Palette.signalLight.color : Palette.text.color.opacity(hasEdge ? 0.42 : 0)).frame(height: 1)
            Rectangle().fill(Palette.text.color.opacity(isLit ? 0.2 : 0.07)).frame(height: 4)
        }
        .mask { LinearGradient(stops: [.init(color: .black.opacity(hasEdge ? 1 : 0), location: 0), .init(color: .black, location: 0.3), .init(color: .black, location: 0.7), .init(color: .black.opacity(hasEdge ? 1 : 0), location: 1)], startPoint: .leading, endPoint: .trailing) }
        .offset(y: ShelfView.ledge)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The place kept free for what is being dragged.
private struct Slot: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Palette.signal.color.opacity(0.45))
            .strokeBorder(Palette.signalLight.color, lineWidth: 1.5)
            .overlay { Image(systemName: "plus").font(.system(size: 16, weight: .semibold)) }
            .frame(width: 42, height: 50)
            .padding(.top, ShelfView.ledge - 51)
            .frame(width: 60, height: ShelfTile.height, alignment: .top)
            .accessibilityHidden(true)
    }
}

/// The empty shelf: one folder. It rises under the pointer, and opens when a drag arrives.
private struct ShelfFolder: View {
    let isOpen: Bool
    let isLifted: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        FolderPicture(isOpen: isOpen || isLifted).frame(width: 62)
            .offset(y: isOpen && !reduceMotion ? -3 : 0)
            .frame(width: 100, height: ShelfView.ledge, alignment: .bottom)
            .frame(maxHeight: .infinity, alignment: .top)
            .accessibilityHidden(true)
    }
}
