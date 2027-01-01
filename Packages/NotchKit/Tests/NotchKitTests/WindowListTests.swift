import CoreGraphics
import Testing
@testable import NotchKit

/// Window lists as macOS 27.2 reported them, reduced to what matters.
@Suite struct WindowListTests {
    private let display = CGRect(x: 0, y: 0, width: 1800, height: 1169)
    private let desktop = ListedWindow(pid: 1, layer: Int(CGWindowLevelForKey(.desktopIconWindow)), frame: CGRect(x: 0, y: 0, width: 1800, height: 1169))
    private let menuBar = ListedWindow(pid: 2, layer: 24, frame: CGRect(x: 0, y: 0, width: 1800, height: 39))
    private func app(_ frame: CGRect) -> ListedWindow { ListedWindow(pid: 3, layer: 0, frame: frame) }

    @Test func findsFullScreenApps() {
        // Below the notch, and a film over the whole display.
        #expect(ListedWindow.isFullScreen(display, in: [menuBar, app(CGRect(x: 0, y: 39, width: 1800, height: 1130))]))
        #expect(ListedWindow.isFullScreen(display, in: [app(display)]))
        // Two apps side by side.
        #expect(ListedWindow.isFullScreen(display, in: [app(CGRect(x: 0, y: 39, width: 895, height: 1130)), app(CGRect(x: 905, y: 39, width: 895, height: 1130))]))
    }

    /// Without the Dock a maximised window is exactly as large as a full-screen one.
    @Test func maximisedWindowsAreNotFullScreen() {
        #expect(!ListedWindow.isFullScreen(display, in: [menuBar, app(CGRect(x: 0, y: 39, width: 1800, height: 1130)), desktop]))
        #expect(!ListedWindow.isFullScreen(display, in: [menuBar, app(CGRect(x: 257, y: 149, width: 1326, height: 786)), desktop]))
        #expect(!ListedWindow.isFullScreen(display, in: []))
    }

    @Test func displaysAreLookedAtOneByOne() {
        let second = CGRect(x: 1800, y: 0, width: 1920, height: 1080)
        let windows = [desktop, app(second)]
        #expect(ListedWindow.isFullScreen(second, in: windows) && !ListedWindow.isFullScreen(display, in: windows))
    }

    @Test func findsOtherNotchApps() {
        let notch = CGRect(x: 790, y: 0, width: 220, height: 38)
        let other = ListedWindow(pid: 9, layer: 27, frame: CGRect(x: 600, y: 0, width: 600, height: 200))
        #expect(ListedWindow.onNotch(notch, display: display, in: [menuBar, desktop, app(display), other]) == [other])
        // A cover for the whole display, a menu, a clock beside the notch, and a window in the middle of the screen.
        for frame in [display, CGRect(x: 700, y: 39, width: 300, height: 400), CGRect(x: 1100, y: 0, width: 300, height: 38), CGRect(x: 600, y: 500, width: 600, height: 200)] {
            #expect(ListedWindow.onNotch(notch, display: display, in: [ListedWindow(pid: 9, layer: 101, frame: frame)]).isEmpty)
        }
    }
}
