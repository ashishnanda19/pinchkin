import AppKit
import Core
import Shelf
import Tools

/// The parts of `NSScreen` the panel depends on, so geometry can be tested without a display.
struct ScreenInfo: Equatable {
    let id: CGDirectDisplayID
    let frame: CGRect
    let menuBarHeight: CGFloat
    let safeTop: CGFloat
    let leftArea: CGRect
    let rightArea: CGRect
    let isMain: Bool

    @MainActor
    init?(_ screen: NSScreen) {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        self.init(
            id: number.uint32Value,
            frame: screen.frame,
            menuBarHeight: screen.frame.maxY - screen.visibleFrame.maxY,
            safeTop: screen.safeAreaInsets.top,
            leftArea: screen.auxiliaryTopLeftArea ?? .zero,
            rightArea: screen.auxiliaryTopRightArea ?? .zero,
            // The first screen is the one with the menu bar; `NSScreen.main` follows keyboard focus instead.
            isMain: screen == NSScreen.screens.first)
    }

    init(id: CGDirectDisplayID, frame: CGRect, menuBarHeight: CGFloat, safeTop: CGFloat,
         leftArea: CGRect, rightArea: CGRect, isMain: Bool) {
        self.id = id
        self.frame = frame
        self.menuBarHeight = menuBarHeight
        self.safeTop = safeTop
        self.leftArea = leftArea
        self.rightArea = rightArea
        self.isMain = isMain
    }
}

/// Where the closed panel sits on one screen.
struct NotchAnchor: Equatable {
    enum Kind { case notch, pill }

    let kind: Kind
    /// The closed shape in global screen coordinates.
    let closed: CGRect
    let screenFrame: CGRect

    /// Gap between the top of the screen and the shape. A notch touches the edge; a pill floats.
    var topGap: CGFloat { screenFrame.maxY - closed.maxY }

    init?(screen: ScreenInfo, pillMode: PillMode) {
        screenFrame = screen.frame
        if screen.safeTop > 0, !screen.leftArea.isEmpty, !screen.rightArea.isEmpty,
           screen.rightArea.minX > screen.leftArea.maxX {
            kind = .notch
            closed = CGRect(
                x: screen.leftArea.maxX, y: screen.frame.maxY - screen.safeTop,
                width: screen.rightArea.minX - screen.leftArea.maxX, height: screen.safeTop)
            return
        }
        guard pillMode == .allScreens || (pillMode == .mainScreen && screen.isMain) else { return nil }
        kind = .pill
        // An auto-hidden menu bar reports no height.
        let bar = screen.menuBarHeight > 0 ? screen.menuBarHeight : NotchLayout.fallbackMenuBarHeight
        let height = max(bar - 2 * NotchLayout.pillGap, NotchLayout.minimumPillHeight)
        closed = CGRect(
            x: screen.frame.midX - NotchLayout.pillWidth / 2, y: screen.frame.maxY - NotchLayout.pillGap - height,
            width: NotchLayout.pillWidth, height: height)
    }
}

/// Outline of the shape in one state.
struct NotchForm: Equatable {
    var size: CGSize
    /// Positive: concave corners that flare into the bezel. Negative: rounded corners.
    var topRadius: CGFloat
    var bottomRadius: CGFloat
}

/// Layout tokens for the panel. All values are points.
enum NotchLayout {
    static let wing: CGFloat = 44
    /// For a price or a temperature beside the closed notch.
    static let wideWing: CGFloat = 78
    static let peekArtwork: CGFloat = 24

    static let openWidth: CGFloat = 480
    static let openRadius: CGFloat = 32
    static let openFlare: CGFloat = 12
    static let artwork: CGFloat = 44
    static let contentInset: CGFloat = 22
    static let contentGap: CGFloat = 6
    static let progressHeight: CGFloat = 14
    static let progressGap: CGFloat = 8
    static let control: CGFloat = 28
    static let controlGap: CGFloat = 14
    static let controlsGap: CGFloat = 4
    static let contentBottom: CGFloat = 10
    /// The volume has a row of its own right below the timeline.
    static let volumeHeight: CGFloat = 20
    static let volumeGap: CGFloat = 2
    static let volumeExtra = volumeGap + volumeHeight
    /// The files tab is wider than the music, so its corners follow those of the panel.
    static let shelfInset: CGFloat = 12
    static let headerInset: CGFloat = 18
    /// Four of them fit beside the hardware notch.
    static let tabWidth: CGFloat = 26
    static let tabGap: CGFloat = 2
    /// The strip with the tabs on a pill. At a notch it is as high as the notch.
    static let pillHeader = (top: CGFloat(6), height: CGFloat(32))
    /// The same for both tabs, so the panel keeps its size.
    static let contentHeight = artwork + progressGap + progressHeight + controlsGap + control

    /// How much higher the open panel gets for a large tool.
    static let tallest = BenchLayout.tallest

    /// The band of light behind the controls: its height, and the distance of its middle from the bottom of the open shape.
    static let lightHeight: CGFloat = 64
    static let lightFromBottom: CGFloat = 50

    /// A notification below the closed notch.
    static let noticeWidth: CGFloat = 392
    static let noticeRadius: CGFloat = 26
    static let noticeInset: CGFloat = 18

    /// Room around the largest form for the flare and the spring's overshoot.
    static let canvasMargin: CGFloat = 40

    static let pillWidth: CGFloat = 120
    static let pillGap: CGFloat = 3
    static let minimumPillHeight: CGFloat = 18
    static let fallbackMenuBarHeight: CGFloat = 24

    /// `extra` is the height of a large tool, or of a notification.
    static func form(for state: NotchState, anchor: NotchAnchor, extra: CGFloat = 0, wing: CGFloat = wing) -> NotchForm {
        let closed = anchor.closed.size
        let isPill = anchor.kind == .pill
        switch state {
        case .hidden, .idle:
            return NotchForm(size: closed, topRadius: isPill ? -closed.height / 2 : 0,
                             bottomRadius: isPill ? closed.height / 2 : 10)
        case .peek:
            return NotchForm(size: CGSize(width: closed.width + 2 * wing, height: closed.height),
                             topRadius: isPill ? -closed.height / 2 : 6, bottomRadius: closed.height / 2)
        case .notice:
            return NotchForm(size: CGSize(width: noticeWidth, height: contentTop(anchor, isNotice: true) + extra), topRadius: isPill ? -noticeRadius : openFlare, bottomRadius: noticeRadius)
        case .expanded, .dropTarget:
            return NotchForm(size: CGSize(width: openWidth, height: contentTop(anchor) + contentHeight + extra + contentBottom),
                             topRadius: isPill ? -openRadius : openFlare, bottomRadius: openRadius)
        }
    }

    /// Distance from the top of the open shape to its content, clear of the hardware notch.
    static func contentTop(_ anchor: NotchAnchor, isNotice: Bool = false) -> CGFloat {
        // A notification has no tabs, which a pill would need room for.
        anchor.kind == .notch ? anchor.closed.height + contentGap : isNotice ? 14 : pillHeader.top + pillHeader.height + contentGap
    }

    /// The fixed window frame. The window never resizes; only the shape inside it moves.
    static func canvas(for anchor: NotchAnchor) -> CGRect {
        let largest = form(for: .expanded, anchor: anchor, extra: tallest)
        let width = largest.size.width + 2 * canvasMargin
        let height = anchor.topGap + largest.size.height + canvasMargin
        return CGRect(x: anchor.closed.midX - width / 2, y: anchor.screenFrame.maxY - height, width: width, height: height)
    }

    /// The part of the screen that reacts to the pointer in a given state.
    static func activeRect(for state: NotchState, anchor: NotchAnchor, extra: CGFloat = 0, wing: CGFloat = wing) -> CGRect {
        let size = form(for: state, anchor: anchor, extra: extra, wing: wing).size
        return CGRect(x: anchor.closed.midX - size.width / 2, y: anchor.closed.maxY - size.height,
                      width: size.width, height: size.height)
    }

    /// Top and height of the strip with the tabs, from the top of the open shape.
    static func header(_ anchor: NotchAnchor) -> (top: CGFloat, height: CGFloat) {
        anchor.kind == .notch ? (0, anchor.closed.height) : pillHeader
    }

    /// The content of the files tab, on the screen. It is higher by `extra` with items on the shelf.
    static func filesRect(_ anchor: NotchAnchor, extra: CGFloat = 0) -> CGRect {
        let open = activeRect(for: .expanded, anchor: anchor, extra: extra)
        return CGRect(x: open.minX + shelfInset, y: open.minY + contentBottom, width: openWidth - 2 * shelfInset, height: contentHeight + extra)
    }

    /// The AirDrop orb of the files tab with the space around it, on the screen.
    static func airDropRect(_ anchor: NotchAnchor, extra: CGFloat = 0) -> CGRect {
        let open = activeRect(for: .expanded, anchor: anchor, extra: extra)
        return CGRect(x: open.maxX - shelfInset - ShelfView.airDropWidth, y: open.minY + contentBottom, width: ShelfView.airDropWidth, height: contentHeight + extra)
    }
}
