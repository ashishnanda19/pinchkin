import AppKit
import ColorSync

/// A display that can show the Stage. The identifier stays the same when it is unplugged, unlike the number of a display.
@MainActor
public struct StageScreen: Identifiable {
    public let id: String
    public let name: String
    let screen: NSScreen

    init?(_ screen: NSScreen) {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue(), let id = CFUUIDCreateString(nil, uuid) else { return nil }
        (self.id, name, self.screen) = (id as String, screen.localizedName, screen)
    }

    /// The one with the menu bar comes first.
    public static var connected: [StageScreen] { NSScreen.screens.compactMap(StageScreen.init) }
}
