import Foundation
import ServiceManagement

enum LaunchAtLogin {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    @discardableResult
    static func setEnabled(_ enabled: Bool) -> Bool {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return true
        } catch {
            NSLog("LaunchAtLogin failed: \(error.localizedDescription)")
            return false
        }
    }

    static func enableOnFirstLaunchIfNeeded() {
        let key = "didConfigureLaunchAtLogin"
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: key) { return }
        _ = setEnabled(true)
        defaults.set(true, forKey: key)
    }
}
