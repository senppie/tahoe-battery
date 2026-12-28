#if os(macOS)
import Foundation
import Observation
import ServiceManagement

/// Manages the app's Launch at Login registration via `SMAppService`.
@Observable
@MainActor
final class LoginItemManager {
    private(set) var isEnabled: Bool = false
    private(set) var lastError: String?

    init() {
        refresh()
    }

    func refresh() {
        isEnabled = SMAppService.mainApp.status == .enabled
    }

    func setEnabled(_ enabled: Bool) {
        lastError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            lastError = error.localizedDescription
        }
        refresh()
    }
}
#endif
