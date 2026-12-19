import Foundation
import ServiceManagement

enum LaunchAtLoginService {
    static func isEnabled() -> Bool {
        if #available(macOS 13.0, *) {
            return SMAppService.mainApp.status == .enabled
        }
        return false
    }

    static func setEnabled(_ enabled: Bool) {
        guard Bundle.main.bundlePath.hasSuffix(".app") else {
            return
        }
        if #available(macOS 13.0, *) {
            do {
                if enabled {
                    if SMAppService.mainApp.status != .enabled {
                        try SMAppService.mainApp.register()
                    }
                } else {
                    if SMAppService.mainApp.status == .enabled {
                        try SMAppService.mainApp.unregister()
                    }
                }
            } catch {
                NSLog("iVinyl: LaunchAtLogin error: \(error.localizedDescription)")
            }
        }
    }
}
