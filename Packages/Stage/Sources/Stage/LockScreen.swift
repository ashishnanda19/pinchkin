import AppKit
import Core

/// The layer of macOS in which the lock screen lives. Private API: public window levels all lie below it.
/// Everything is looked up while running. If a macOS version lacks a part, there is no layer, and the lock screen stays as it is.
/// The lists of arguments were read from the code of macOS 27.2.1 and tried on a locked screen.
@MainActor
public final class LockScreenLayer {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Create = @convention(c) (Int32, Int32, CFDictionary?) -> UInt64
    private typealias SetLevel = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias GetLevel = @convention(c) (Int32, UInt64) -> Int32
    private typealias Show = @convention(c) (Int32, CFArray) -> Int32
    private typealias AddWindows = @convention(c) (Int32, UInt64, CFArray, Int32) -> Int32
    private typealias Destroy = @convention(c) (Int32, UInt64) -> Int32

    /// Just in front of the lock screen's window (2004), which is opaque: it holds the wallpaper, the clock and the password field.
    /// The Stage covers all of it, draws clock and user itself, and opens for the password field while someone types.
    public static let windowLevel = 2005
    /// The black behind everything on the lock screen.
    static let backgroundLevel = 2001
    public static let isAvailable = Functions() != nil

    private struct Functions {
        let connection: Connection, create: Create, setLevel: SetLevel, getLevel: GetLevel, show: Show, add: AddWindows, destroy: Destroy
        let level: Int32

        init?() {
            guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW) else { return nil }
            func find<T>(_ name: String, _ type: T.Type) -> T? { dlsym(library, name).map { unsafeBitCast($0, to: type) } }
            guard let connection = find("SLSMainConnectionID", Connection.self), let create = find("SLSSpaceCreate", Create.self),
                  let setLevel = find("SLSSpaceSetAbsoluteLevel", SetLevel.self), let getLevel = find("SLSSpaceGetAbsoluteLevel", GetLevel.self),
                  let show = find("SLSShowSpaces", Show.self), let add = find("SLSSpaceAddWindowsAndRemoveFromSpaces", AddWindows.self),
                  let destroy = find("SLSSpaceDestroy", Destroy.self), let level = dlsym(library, "kSLSSpaceAbsoluteLevelScreenLock") else { return nil }
            (self.connection, self.create, self.setLevel, self.getLevel, self.show, self.add, self.destroy) = (connection, create, setLevel, getLevel, show, add, destroy)
            self.level = level.load(as: Int32.self)
        }
    }

    private let functions: Functions
    private let space: UInt64

    public init?() {
        guard let functions = Functions() else { return nil }
        let connection = functions.connection(), space = functions.create(connection, 1, nil)
        guard space != 0 else { return nil }
        _ = functions.setLevel(connection, space, functions.level)
        guard functions.getLevel(connection, space) == functions.level else {
            _ = functions.destroy(connection, space)
            return nil
        }
        _ = functions.show(connection, [NSNumber(value: space)] as CFArray)
        (self.functions, self.space) = (functions, space)
    }

    /// The window must be on screen already. 7 stands for all kinds of ordinary Spaces, which it leaves.
    public func take(_ window: NSWindow) { _ = functions.add(functions.connection(), space, [NSNumber(value: window.windowNumber)] as CFArray, 7) }

    public func remove() { _ = functions.destroy(functions.connection(), space) }

    /// Undocumented key, tried on macOS 27.2.1. Without it the answer is no, and nothing is ever shown.
    public static var isLocked: Bool { (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false }
    public static let locked = Notification.Name("com.apple.screenIsLocked"), unlocked = Notification.Name("com.apple.screenIsUnlocked")

    /// One window on screen, as macOS lists them from front to back.
    struct Listed: Equatable {
        let number: Int, owner: String, level: Int
    }

    /// For a small window of ours: whether a question of macOS lies behind it.
    public static func isInTheWay(_ window: NSWindow) -> Bool { hidesMore(than: NSScreen.screens.count, behind: [window.windowNumber], in: windowsOnScreen()) }

    static func windowsOnScreen() -> [Listed] {
        (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap {
            guard let number = $0[kCGWindowNumber as String] as? Int, let owner = $0[kCGWindowOwnerName as String] as? String, let level = $0[kCGWindowLayer as String] as? Int else { return nil }
            return Listed(number: number, owner: owner, level: level)
        }
    }

    /// Whether the Stage may hide more than the usual lock screen: behind it lies more than the one known window for each display, such as a question of macOS.
    static func hidesMore(than displays: Int, behind ours: Set<Int>, in windows: [Listed]) -> Bool {
        guard let front = windows.firstIndex(where: { ours.contains($0.number) }) else { return false }
        return windows[front...].count { $0.owner == "loginwindow" && $0.level > backgroundLevel } > displays
    }
}
