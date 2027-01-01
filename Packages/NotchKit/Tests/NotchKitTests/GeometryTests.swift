import AppKit
import Core
import DesignSystem
import NowPlaying
import Shelf
import Today
import Tools
import Transforms
import SwiftUI
import Testing
@testable import NotchKit

extension ScreenInfo {
    /// The values measured on a MacBook Pro.
    static let macBook = ScreenInfo(
        id: 1, frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), menuBarHeight: 39, safeTop: 38,
        leftArea: CGRect(x: 0, y: 1131, width: 790, height: 38),
        rightArea: CGRect(x: 1010, y: 1131, width: 790, height: 38), isMain: true)

    static func external(id: CGDirectDisplayID = 2, origin: CGPoint = CGPoint(x: 1800, y: 200),
                         menuBar: CGFloat = 30, isMain: Bool = false) -> ScreenInfo {
        ScreenInfo(id: id, frame: CGRect(origin: origin, size: CGSize(width: 2560, height: 1440)), menuBarHeight: menuBar,
                   safeTop: 0, leftArea: .zero, rightArea: .zero, isMain: isMain)
    }
}

@Suite struct GeometryTests {
    private let notch = NotchAnchor(screen: .macBook, pillMode: .off)!

    @Test func notchMatchesTheMeasuredRect() {
        #expect(notch.kind == .notch)
        #expect(notch.closed == CGRect(x: 790, y: 1131, width: 220, height: 38))
        #expect(notch.topGap == 0)
    }

    @Test func notchFollowsAnOffsetScreen() throws {
        let s = ScreenInfo.macBook
        let moved = ScreenInfo(
            id: 1, frame: s.frame.offsetBy(dx: -1800, dy: 300), menuBarHeight: 39, safeTop: 38,
            leftArea: s.leftArea.offsetBy(dx: -1800, dy: 300), rightArea: s.rightArea.offsetBy(dx: -1800, dy: 300), isMain: false)
        #expect(try #require(NotchAnchor(screen: moved, pillMode: .off)).closed == notch.closed.offsetBy(dx: -1800, dy: 300))
    }

    @Test func pillModeDecidesExternalScreens() {
        let main = ScreenInfo.external(isMain: true), second = ScreenInfo.external()
        #expect(NotchAnchor(screen: main, pillMode: .off) == nil)
        #expect(NotchAnchor(screen: main, pillMode: .mainScreen)?.kind == .pill)
        #expect(NotchAnchor(screen: second, pillMode: .mainScreen) == nil)
        #expect(NotchAnchor(screen: second, pillMode: .allScreens)?.kind == .pill)
    }

    @Test func pillFloatsInsideTheMenuBar() throws {
        let screen = ScreenInfo.external()
        let pill = try #require(NotchAnchor(screen: screen, pillMode: .allScreens))
        #expect(pill.closed.midX == screen.frame.midX)
        #expect(pill.topGap == 3)
        #expect(pill.closed.minY >= screen.frame.maxY - screen.menuBarHeight)
    }

    @Test func pillSurvivesAHiddenMenuBar() throws {
        let pill = try #require(NotchAnchor(screen: .external(menuBar: 0), pillMode: .allScreens))
        #expect(pill.closed.height == 18)
    }

    @Test func idleIsExactlyTheNotch() { #expect(NotchLayout.activeRect(for: .idle, anchor: notch) == notch.closed) }

    @Test func peekAddsAWingOnEachSide() {
        #expect(NotchLayout.activeRect(for: .peek, anchor: notch) == notch.closed.insetBy(dx: -44, dy: 0))
    }

    @Test(arguments: NotchState.allCases) func canvasHoldsEveryState(state: NotchState) throws {
        for anchor in [notch, try #require(NotchAnchor(screen: .external(), pillMode: .allScreens))] {
            let flare = max(NotchLayout.form(for: state, anchor: anchor).topRadius, 0)
            let rect = NotchLayout.activeRect(for: state, anchor: anchor).insetBy(dx: -flare, dy: 0)
            #expect(NotchLayout.canvas(for: anchor).contains(rect))
            let tall = NotchLayout.activeRect(for: state, anchor: anchor, extra: NotchLayout.tallest)
            #expect(NotchLayout.canvas(for: anchor).contains(tall) && tall.maxY == NotchLayout.activeRect(for: state, anchor: anchor).maxY)
            #expect(tall.height > rect.height || state != .expanded)
        }
    }

    /// Tabs on the left and the Stage button on the right must stay clear of the camera.
    @Test func headerFitsBesideTheNotch() {
        let side = (NotchLayout.openWidth - notch.closed.width) / 2
        #expect(NotchLayout.headerInset + 3 * NotchLayout.tabWidth + 2 * NotchLayout.tabGap < side)
        #expect(NotchLayout.headerInset + BatteryView.width + 4 + NotchLayout.tabGap + NotchLayout.control < side)
    }

    @Test func airDropSquareIsInsideTheOpenPanel() throws {
        for anchor in [notch, try #require(NotchAnchor(screen: .external(), pillMode: .allScreens))] {
            let open = NotchLayout.activeRect(for: .expanded, anchor: anchor), square = NotchLayout.airDropRect(anchor)
            #expect(open.contains(square) && square.maxY == open.maxY - NotchLayout.contentTop(anchor))
        }
    }

    @Test func openContentClearsTheNotch() {
        #expect(NotchLayout.contentTop(notch) > notch.closed.height)
    }

    @Test func openPanelTouchesTheTopEdge() {
        #expect(NotchLayout.activeRect(for: .expanded, anchor: notch).maxY == notch.closed.maxY)
    }
}

@Suite struct ShapeTests {
    private let rect = CGRect(x: 0, y: 0, width: 640, height: 200)

    @Test func concaveCornersFlareOutward() {
        let path = NotchShape(form: NotchForm(size: CGSize(width: 200, height: 100), topRadius: 12, bottomRadius: 20)).path(in: rect)
        #expect(path.boundingRect == CGRect(x: 208, y: 0, width: 224, height: 100))
        #expect(path.contains(CGPoint(x: 219, y: 0.5)))
        #expect(!path.contains(CGPoint(x: 212, y: 9)))
        #expect(!path.contains(CGPoint(x: 221, y: 99)))
    }

    @Test func roundedCornersStayInside() {
        let path = NotchShape(form: NotchForm(size: CGSize(width: 120, height: 24), topRadius: -12, bottomRadius: 12)).path(in: rect)
        #expect(path.boundingRect == CGRect(x: 260, y: 0, width: 120, height: 24))
        #expect(!path.contains(CGPoint(x: 261, y: 1)))
    }

    @Test func overshootNeverBreaksThePath() {
        for (w, h, t, b) in [(0.0, 0.0, 5.0, 5.0), (-4, 10, -9, 9), (30, 10, 40, 40)] {
            let path = NotchShape(form: NotchForm(size: CGSize(width: w, height: h), topRadius: t, bottomRadius: b)).path(in: rect)
            #expect(path.boundingRect.width.isFinite && path.boundingRect.height.isFinite)
        }
    }

    /// A bounce on the way back would lift the panel above the notch's lower edge.
    @Test func closingNeverOvershoots() {
        let spring = Spring(response: Motion.settle.response, dampingRatio: Motion.settle.damping)
        for step in 0...200 { #expect(spring.value(target: 1.0, time: Double(step) / 100) <= 1.0001) }
    }

    @Test func animatableDataRoundTrips() {
        let form = NotchForm(size: CGSize(width: 1, height: 2), topRadius: 3, bottomRadius: 4)
        var shape = NotchShape(form: NotchForm(size: .zero, topRadius: 0, bottomRadius: 0))
        shape.animatableData = NotchShape(form: form).animatableData
        #expect(shape.form == form)
    }
}

@Test(arguments: [(0.0, "0:00"), (65.9, "1:05"), (3725, "1:02:05"), (-3, "0:00"), (.infinity, "0:00")])
func clockFormat(seconds: Double, expected: String) { #expect(TimeFormat.clock(seconds) == expected) }

@MainActor
@Suite struct CoordinatorTests {
    /// Far off-screen, so the test never draws over the user's work.
    private static func screen(_ id: CGDirectDisplayID, width: CGFloat = 2560) -> ScreenInfo {
        ScreenInfo(id: id, frame: CGRect(x: 60000 + CGFloat(id) * 4000, y: 60000, width: width, height: 1440), menuBarHeight: 30,
                   safeTop: 0, leftArea: .zero, rightArea: .zero, isMain: false)
    }

    @Test func panelsFollowDisplayChanges() throws {
        _ = NSApplication.shared
        let suite = "NotchKitTests-\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: UserDefaults(suiteName: suite)!)
        settings.pillMode = .allScreens
        let folder = FileManager.default.temporaryDirectory.appending(path: suite)
        let shelf = ShelfStore(support: folder, cache: folder, expiry: { .day })
        let coordinator = NotchCoordinator(
            store: PlaybackStore(provider: MockNowPlayingProvider()), volume: VolumeStore(source: SampleVolume()), settings: settings, calendar: CalendarStore(source: SampleDay()), battery: BatteryStore(), tools: .sample(settings: settings, day: SampleDay(), tray: Tray(files: { [] }, add: { _ in false }, pick: { _ in })), shelf: shelf, shelfActions: ShelfActions(shelf: shelf), dispatcher: ActionDispatcher { _ in })
        defer { coordinator.stop() }

        coordinator.apply([Self.screen(1), Self.screen(2)])
        #expect(coordinator.panels.keys.sorted() == [1, 2])
        let first = try #require(coordinator.panels[1]), second = try #require(coordinator.panels[2])

        first.panel.displayIfNeeded()
        first.host.updateTrackingAreas()
        #expect(first.host.trackingAreas.isEmpty, "a closed panel ignores mouse movement")

        coordinator.apply([Self.screen(1), Self.screen(2)])
        #expect(coordinator.panels[1] === first, "an unchanged screen keeps its panel")

        coordinator.apply([Self.screen(1, width: 1920), Self.screen(2)])
        #expect(coordinator.panels[1] !== first, "a new resolution rebuilds the panel")
        #expect(!first.panel.isVisible)
        #expect(coordinator.panels[2] === second)

        coordinator.apply([Self.screen(1, width: 1920)])
        #expect(coordinator.panels.keys.sorted() == [1], "a disconnected screen loses its panel")
        #expect(!second.panel.isVisible)

        settings.pillMode = .off
        coordinator.apply([Self.screen(1, width: 1920)])
        #expect(coordinator.panels.isEmpty)
    }
}

@Test func scheduleStopsWhenNotPlaying() {
    let start = Date(timeIntervalSince1970: 0)
    #expect(Array(TickSchedule(interval: 0.5, isRunning: false).entries(from: start, mode: .normal)) == [start])
    #expect(Array(TickSchedule(interval: 0.5, isRunning: true).entries(from: start, mode: .normal).prefix(3))
        == [start, start + 0.5, start + 1])
}

@Suite struct PrismTests {
    /// Bands that cross would fold the colours over each other.
    @Test func bandsNeverCross() {
        for frame in stride(from: 0, to: PrismFrames.count, by: 5) {
            for x in stride(from: 0.0, through: 1, by: 0.05) {
                let bands = PrismFrames.bands(x: x, time: Double(frame) / PrismFrames.framesPerSecond)
                #expect(zip(bands, bands.dropFirst()).allSatisfy { $0 < $1 })
            }
        }
    }

    @Test func loopHasNoSeam() {
        for x in [0.1, 0.5, 0.9] {
            let start = PrismFrames.bands(x: x, time: 0), end = PrismFrames.bands(x: x, time: PrismFrames.loop)
            #expect(zip(start, end).allSatisfy { abs($0 - $1) < 1e-9 })
        }
    }

    @Test func lightFadesOutAtBothEnds() {
        #expect(PrismFrames.brightness(x: 0) == 0 && PrismFrames.brightness(x: 1) == 0)
        #expect(PrismFrames.brightness(x: 0.4) > 0.9)
    }

    /// The wave swings past the picture in some frames. It must fade there, not stop in a straight line.
    @Test func lightHasNoCutEdge() throws {
        for frame in stride(from: 0, to: PrismFrames.count, by: 4) {
            let image = try #require(PrismFrames.image(at: frame))
            let data = try #require(image.dataProvider?.data as Data?)
            for row in [0, PrismFrames.height - 1] {
                for column in 0..<PrismFrames.width {
                    #expect(data[row * image.bytesPerRow + column * 4 + 3] <= 8)
                }
            }
        }
    }

    @Test func framesRender() async {
        let image = PrismFrames.image(at: 0)
        #expect(image?.width == PrismFrames.width && image?.height == PrismFrames.height)
        #expect(await PrismFrames.shared.value.count == PrismFrames.count)
    }

    /// The tools count with the same sizes.
    @Test func benchFitsTheTab() {
        #expect(BenchLayout.low == NotchLayout.contentHeight && BenchLayout.width == NotchLayout.openWidth - 2 * NotchLayout.shelfInset)
        #expect(Tool.allCases.allSatisfy { BenchLayout.extra(for: $0) <= NotchLayout.tallest } && BenchLayout.extra(for: nil) <= NotchLayout.tallest)
    }
}
