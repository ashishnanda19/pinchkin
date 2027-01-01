import Core
import Foundation
import IOKit.pwr_mgt

/// Asks macOS not to switch the display off by itself. The user can still do it, and closing the lid works as always.
@MainActor
final class DisplayAwake {
    private var request: IOPMAssertionID?

    var isOn: Bool {
        get { request != nil }
        set {
            guard newValue != isOn else { return }
            if let request {
                IOPMAssertionRelease(request)
                self.request = nil
                return
            }
            var id = IOPMAssertionID(0)
            // The name is what `pmset -g assertions` and Activity Monitor show.
            let result = IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "\(AppInfo.name) on the lock screen" as CFString, &id)
            if result == kIOReturnSuccess { request = id } else { Log.stage.error("macOS did not keep the display on: \(result)") }
        }
    }
}
