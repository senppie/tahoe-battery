#if os(macOS)
import Foundation
import ObjectiveC
import Observation

/// Manages macOS battery power settings:
/// - Low Power Mode (via `pmset -a lowpowermode` with native macOS admin authentication)
/// - Charge Limit (80–100%) and Optimized Battery Charging (via macOS's `PowerUISmartChargeClient`
///   with runtime type-encoding verification so selectors never mismatch across OS updates).
@Observable
@MainActor
final class PowerControlsManager {
    private(set) var isChargeLimitSupported = false
    private(set) var isOptimizedChargingSupported = false

    private(set) var isChargeLimitEnabled = false
    private(set) var chargeLimit: Int = 100
    private(set) var availableChargeLimits: [Int] = [80, 85, 90, 95, 100]
    private(set) var isOptimizedChargingEnabled = false

    private(set) var isUpdatingLowPowerMode = false
    private(set) var lastError: String?

    @ObservationIgnored
    private let powerUIClient: AnyObject?
    @ObservationIgnored
    private let powerUIClass: AnyClass?

    private typealias InitClientFn = @convention(c) (AnyObject, Selector, NSString) -> AnyObject?
    private typealias BoolGetterFn = @convention(c) (AnyObject, Selector) -> Bool
    private typealias UIntErrFn = @convention(c) (AnyObject, Selector, AutoreleasingUnsafeMutablePointer<NSError?>?) -> UInt
    private typealias U8ErrFn = @convention(c) (AnyObject, Selector, AutoreleasingUnsafeMutablePointer<NSError?>?) -> UInt8
    private typealias SetU8ErrFn = @convention(c) (AnyObject, Selector, UInt8, AutoreleasingUnsafeMutablePointer<NSError?>?) -> Bool
    private typealias BoolErrFn = @convention(c) (AnyObject, Selector, AutoreleasingUnsafeMutablePointer<NSError?>?) -> Bool
    private typealias ObjErrFn = @convention(c) (AnyObject, Selector, AutoreleasingUnsafeMutablePointer<NSError?>?) -> AnyObject?

    init() {
        if let bundle = Bundle(path: "/System/Library/PrivateFrameworks/PowerUI.framework"),
           bundle.load(),
           let cls = NSClassFromString("PowerUISmartChargeClient") as? NSObject.Type,
           let initMethod = class_getInstanceMethod(cls, NSSelectorFromString("initWithClientName:")),
           let enc = method_getTypeEncoding(initMethod),
           String(cString: enc).hasPrefix("@") {
            let alloc = cls.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue()
            if let alloc {
                let initImp = unsafeBitCast(method_getImplementation(initMethod), to: InitClientFn.self)
                let client = initImp(alloc, NSSelectorFromString("initWithClientName:"), "TahoeBattery" as NSString)
                self.powerUIClient = client
                self.powerUIClass = cls
            } else {
                self.powerUIClient = nil
                self.powerUIClass = nil
            }
        } else {
            self.powerUIClient = nil
            self.powerUIClass = nil
        }

        refresh()
    }

    func refresh() {
        guard let client = powerUIClient, let cls = powerUIClass else {
            isChargeLimitSupported = false
            isOptimizedChargingSupported = false
            return
        }

        if let fn: BoolGetterFn = resolve(cls, selector: "isMCLSupported", expectedPrefix: "B") {
            isChargeLimitSupported = fn(client, NSSelectorFromString("isMCLSupported"))
        }

        if let fn: BoolGetterFn = resolve(cls, selector: "isOBCSupported", expectedPrefix: "B") {
            isOptimizedChargingSupported = fn(client, NSSelectorFromString("isOBCSupported"))
        }

        if isChargeLimitSupported {
            var error: NSError?
            if let fn: ObjErrFn = resolve(cls, selector: "availableChargeLimitsWithError:", expectedPrefix: "@"),
               let rawLimits = fn(client, NSSelectorFromString("availableChargeLimitsWithError:"), &error) as? [NSNumber],
               !rawLimits.isEmpty {
                availableChargeLimits = rawLimits.map(\.intValue).sorted()
            }

            error = nil
            if let fn: UIntErrFn = resolve(cls, selector: "isMCLCurrentlyEnabled:", expectedPrefix: "Q") {
                let enabledState = fn(client, NSSelectorFromString("isMCLCurrentlyEnabled:"), &error)
                if error == nil {
                    isChargeLimitEnabled = enabledState != 0
                }
            }

            error = nil
            if let fn: U8ErrFn = resolve(cls, selector: "getMCLLimitWithError:", expectedPrefix: "C") {
                let rawLimit = Int(fn(client, NSSelectorFromString("getMCLLimitWithError:"), &error))
                if error == nil && (50...100).contains(rawLimit) {
                    chargeLimit = isChargeLimitEnabled ? rawLimit : 100
                }
            }
        }

        if isOptimizedChargingSupported {
            var error: NSError?
            if let fn: UIntErrFn = resolve(cls, selector: "isSmartChargingCurrentlyEnabled:", expectedPrefix: "Q") {
                let obcState = fn(client, NSSelectorFromString("isSmartChargingCurrentlyEnabled:"), &error)
                if error == nil {
                    isOptimizedChargingEnabled = obcState != 0
                }
            }
        }
    }

    func setChargeLimit(_ limit: Int) {
        lastError = nil
        guard let client = powerUIClient, let cls = powerUIClass, isChargeLimitSupported else {
            lastError = "Charge Limit isn’t available on this Mac."
            return
        }

        let clamped = min(max(limit, 80), 100)
        var error: NSError?

        if clamped >= 100 {
            if let fn: BoolErrFn = resolve(cls, selector: "disableMCL:", expectedPrefix: "B") {
                let ok = fn(client, NSSelectorFromString("disableMCL:"), &error)
                if !ok {
                    // Fallback: explicitly set limit to 100% if disable fails.
                    if let setFn: SetU8ErrFn = resolve(cls, selector: "setMCLLimit:error:", expectedPrefix: "B") {
                        error = nil
                        let fallbackOK = setFn(client, NSSelectorFromString("setMCLLimit:error:"), 100, &error)
                        if !fallbackOK {
                            lastError = error?.localizedDescription ?? "Couldn’t update Charge Limit."
                        }
                    } else {
                        lastError = error?.localizedDescription ?? "Couldn’t update Charge Limit."
                    }
                }
            }
        } else {
            // Note: Do NOT call enableMCL: after setMCLLimit:error: because enableMCL: resets the target to 80%.
            if let fn: SetU8ErrFn = resolve(cls, selector: "setMCLLimit:error:", expectedPrefix: "B") {
                let ok = fn(client, NSSelectorFromString("setMCLLimit:error:"), UInt8(clamped), &error)
                if !ok {
                    lastError = error?.localizedDescription ?? "Couldn’t set Charge Limit to \(clamped)%."
                }
            }
        }

        refresh()
    }

    func setOptimizedChargingEnabled(_ enabled: Bool) {
        lastError = nil
        guard let client = powerUIClient, let cls = powerUIClass, isOptimizedChargingSupported else {
            lastError = "Optimized Battery Charging isn’t available on this Mac."
            return
        }

        let selectorName = enabled ? "enableSmartCharging:" : "disableSmartCharging:"
        guard let fn: BoolErrFn = resolve(cls, selector: selectorName, expectedPrefix: "B") else {
            lastError = "Optimized Battery Charging control isn’t supported on this macOS version."
            return
        }

        var error: NSError?
        let ok = fn(client, NSSelectorFromString(selectorName), &error)
        if !ok {
            lastError = error?.localizedDescription ?? "Couldn’t update Optimized Battery Charging."
        }

        refresh()
    }

    /// Toggles Low Power Mode via `pmset -a lowpowermode` using macOS's native administrator prompt.
    func setLowPowerMode(_ enabled: Bool, onComplete: @escaping @MainActor () -> Void) {
        lastError = nil
        isUpdatingLowPowerMode = true
        let flag = enabled ? "1" : "0"

        Task {
            let errorMessage = await Task.detached(priority: .userInitiated) {
                Self.runLowPowerModeScript(flag: flag)
            }.value

            isUpdatingLowPowerMode = false
            if let errorMessage {
                lastError = errorMessage
            }
            onComplete()
        }
    }

    nonisolated private static func runLowPowerModeScript(flag: String) -> String? {
        let scriptSource = "do shell script \"/usr/bin/pmset -a lowpowermode \(flag)\" with administrator privileges"
        var errorInfo: NSDictionary?
        let script = NSAppleScript(source: scriptSource)
        _ = script?.executeAndReturnError(&errorInfo)

        guard let errorInfo else {
            return nil
        }
        let errorNumber = errorInfo[NSAppleScript.errorNumber] as? Int
        // -128 = user clicked Cancel in the authentication prompt.
        if errorNumber == -128 {
            return nil
        }
        return (errorInfo[NSAppleScript.errorMessage] as? String) ?? "Couldn’t change Low Power Mode."
    }

    private func resolve<T>(_ cls: AnyClass, selector name: String, expectedPrefix: String) -> T? {
        let selector = NSSelectorFromString(name)
        guard let method = class_getInstanceMethod(cls, selector),
              let encoding = method_getTypeEncoding(method),
              String(cString: encoding).hasPrefix(expectedPrefix) else {
            return nil
        }
        return unsafeBitCast(method_getImplementation(method), to: T.self)
    }
}
#endif
