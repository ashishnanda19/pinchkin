import AppKit
import Observation

/// One window on screen, as macOS lists it for every app. Titles would need a permission; these fields do not.
struct ListedWindow: Equatable {
    let pid: pid_t
    let layer: Int
    /// Counted from the top left of the main display, like `CGDisplayBounds`.
    let frame: CGRect

    static func all() -> [ListedWindow] {
        guard let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] else { return [] }
        return list.compactMap { window in
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t, let layer = window[kCGWindowLayer as String] as? Int,
                  window[kCGWindowAlpha as String] as? Double ?? 1 > 0, let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return ListedWindow(pid: pid, layer: layer, frame: frame)
        }
    }

    /// Whether `display` shows a full-screen app or a full-screen pair. A maximised window with a hidden Dock has the same
    /// size, but behind it lies the desktop: every normal Space has windows on the level of the desktop icons, and a
    /// full-screen Space has none (looked up with a test app on macOS 27.2).
    static func isFullScreen(_ display: CGRect, in windows: [ListedWindow]) -> Bool {
        let desktop = Int(CGWindowLevelForKey(.desktopIconWindow))
        guard !windows.contains(where: { $0.layer == desktop && $0.frame.intersects(display) }) else { return false }
        return windows.contains {
            $0.layer == 0 && abs($0.frame.maxY - display.maxY) < 2 && $0.frame.height > display.height * 0.9 && $0.frame.intersection(display).width > display.width * 0.2
        }
    }

    /// Windows that lie on the notch as another notch app's would: at the top edge, over the menu bar, and neither as
    /// wide as a replacement for the menu bar nor as tall as a cover for the whole screen.
    static func onNotch(_ notch: CGRect, display: CGRect, in windows: [ListedWindow]) -> [ListedWindow] {
        windows.filter {
            $0.layer >= Int(CGWindowLevelForKey(.mainMenuWindow)) && $0.frame.minY < display.minY + 2
                && $0.frame.minX <= notch.midX && $0.frame.maxX >= notch.midX && $0.frame.width >= notch.width * 0.8
                && $0.frame.width < display.width * 0.7 && $0.frame.height < display.height * 0.6
        }
    }
}

/// Another app that also draws in the notch, for the menu and the settings.
@MainActor
@Observable
public final class NotchNeighbour {
    public internal(set) var name: String?
    #if DEBUG
    /// For the pictures of the settings probe.
    public func pretend(_ name: String?) { self.name = name }
    #endif
}
