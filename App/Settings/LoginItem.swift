import Core
import Observation
import ServiceManagement

/// Opens the app when the user logs in. macOS keeps this setting, and the user can change it in System Settings too.
@MainActor
@Observable
final class LoginItem {
    private(set) var isOn = false
    /// Registered, but the user has to allow it in System Settings.
    private(set) var needsApproval = false
    private(set) var failed = false

    init() { refresh() }

    func refresh() {
        let status = SMAppService.mainApp.status
        (isOn, needsApproval) = (status == .enabled || status == .requiresApproval, status == .requiresApproval)
    }

    func set(_ isOn: Bool) {
        failed = false
        do {
            if isOn { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            // Refusing in System Settings also ends here; that is explained by `needsApproval`.
            failed = SMAppService.mainApp.status != .requiresApproval
            Log.app.error("login item: \((error as NSError).code)")
        }
        refresh()
    }

    func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}
