#if os(macOS)
import Foundation
import IOKit
import IOKit.ps
import Observation

/// Monitors the Mac's battery status, Low Power Mode, and optional power adapter details
/// using `IOKit.ps` run-loop notifications and `ProcessInfo` power-state updates.
@Observable
@MainActor
final class BatteryMonitor {
    private(set) var state: BatteryState = .unavailable

    @ObservationIgnored
    private var powerSourceRunLoopSource: CFRunLoopSource?
    @ObservationIgnored
    private var powerStateObserver: NSObjectProtocol?
    @ObservationIgnored
    private var callbackContext: UnsafeMutableRawPointer?

    init() {
        refresh()
        startMonitoring()
    }

    deinit {
        if let source = powerSourceRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode)
            CFRunLoopSourceInvalidate(source)
        }
        if let observer = powerStateObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let context = callbackContext {
            Unmanaged<BatteryMonitorBox>.fromOpaque(context).release()
        }
    }

    /// Reads the latest battery snapshot immediately from IOKit and ProcessInfo.
    func refresh() {
        let isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let adapterWatts = Self.readAdapterWatts()
        let details = Self.readSmartBatteryDetails()

        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef],
              !list.isEmpty else {
            state = BatteryState(
                hasBattery: false,
                percentage: 0,
                powerSource: .acPower,
                isCharging: false,
                isCharged: false,
                timeToEmptyMinutes: nil,
                timeToFullMinutes: nil,
                isLowPowerModeEnabled: isLowPower,
                cycleCount: nil,
                healthPercent: nil,
                adapterWatts: adapterWatts,
                currentCapacityMAh: nil,
                maxCapacityMAh: nil
            )
            return
        }

        // Prefer the internal battery when multiple power sources exist.
        var batteryDescription: [String: Any]?
        var upsDescription: [String: Any]?

        for source in list {
            guard let description = IOPSGetPowerSourceDescription(snapshot, source)?.takeUnretainedValue() as? [String: Any] else {
                continue
            }
            let type = description[kIOPSTypeKey] as? String
            if type == kIOPSInternalBatteryType {
                batteryDescription = description
                break
            } else if type == kIOPSUPSType && upsDescription == nil {
                upsDescription = description
            }
        }

        guard let description = batteryDescription ?? upsDescription else {
            state = BatteryState(
                hasBattery: false,
                percentage: 0,
                powerSource: .acPower,
                isCharging: false,
                isCharged: false,
                timeToEmptyMinutes: nil,
                timeToFullMinutes: nil,
                isLowPowerModeEnabled: isLowPower,
                cycleCount: nil,
                healthPercent: nil,
                adapterWatts: adapterWatts,
                currentCapacityMAh: nil,
                maxCapacityMAh: nil
            )
            return
        }

        let isPresent = (description[kIOPSIsPresentKey] as? Bool) ?? true
        let currentCapacity = description[kIOPSCurrentCapacityKey] as? Int ?? 0
        let maxCapacity = description[kIOPSMaxCapacityKey] as? Int ?? 100
        let percentage = maxCapacity > 0
            ? Int((Double(currentCapacity) / Double(maxCapacity) * 100.0).rounded())
            : 0

        let powerSourceString = description[kIOPSPowerSourceStateKey] as? String
        let powerSource: BatteryState.PowerSource
        switch powerSourceString {
        case kIOPSBatteryPowerValue:
            powerSource = .battery
        case kIOPSACPowerValue:
            powerSource = .acPower
        default:
            if (description[kIOPSTypeKey] as? String) == kIOPSUPSType {
                powerSource = .ups
            } else {
                powerSource = .unknown
            }
        }

        let isCharging = (description[kIOPSIsChargingKey] as? Bool) ?? false
        let isCharged = (description[kIOPSIsChargedKey] as? Bool) ?? false

        let rawTimeToEmpty = description[kIOPSTimeToEmptyKey] as? Int
        let timeToEmpty = (rawTimeToEmpty ?? -1) > 0 ? rawTimeToEmpty : nil

        let rawTimeToFull = description[kIOPSTimeToFullChargeKey] as? Int
        let timeToFull = (rawTimeToFull ?? -1) > 0 ? rawTimeToFull : nil

        state = BatteryState(
            hasBattery: isPresent,
            percentage: min(max(percentage, 0), 100),
            powerSource: powerSource,
            isCharging: isCharging,
            isCharged: isCharged,
            timeToEmptyMinutes: timeToEmpty,
            timeToFullMinutes: timeToFull,
            isLowPowerModeEnabled: isLowPower,
            cycleCount: details.cycleCount,
            healthPercent: details.healthPercent,
            adapterWatts: powerSource == .acPower ? adapterWatts : nil,
            currentCapacityMAh: details.currentCapacityMAh,
            maxCapacityMAh: details.maxCapacityMAh
        )
    }

    private func startMonitoring() {
        let box = BatteryMonitorBox(monitor: self)
        let context = Unmanaged.passRetained(box).toOpaque()
        callbackContext = context

        let callback: IOPowerSourceCallbackType = { pointer in
            guard let pointer else { return }
            let box = Unmanaged<BatteryMonitorBox>.fromOpaque(pointer).takeUnretainedValue()
            Task { @MainActor in
                box.monitor?.refresh()
            }
        }

        if let runLoopSource = IOPSNotificationCreateRunLoopSource(callback, context)?.takeRetainedValue() {
            powerSourceRunLoopSource = runLoopSource
            CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .defaultMode)
        }

        powerStateObserver = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let monitor = self else { return }
            Task { @MainActor in
                monitor.refresh()
            }
        }
    }

    private static func readAdapterWatts() -> Int? {
        guard let details = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any] else {
            return nil
        }
        if let watts = details[kIOPSPowerAdapterWattsKey] as? Int, watts > 0 {
            return watts
        }
        return nil
    }

    private static func readSmartBatteryDetails() -> (
        cycleCount: Int?,
        healthPercent: Int?,
        currentCapacityMAh: Int?,
        maxCapacityMAh: Int?
    ) {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("AppleSmartBattery")
        )
        guard service != 0 else {
            return (nil, nil, nil, nil)
        }
        defer { IOObjectRelease(service) }

        var propertiesRef: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(
            service,
            &propertiesRef,
            kCFAllocatorDefault,
            0
        ) == KERN_SUCCESS,
              let properties = propertiesRef?.takeRetainedValue() as? [String: Any] else {
            return (nil, nil, nil, nil)
        }

        let batteryData = properties["BatteryData"] as? [String: Any]
        let cycleCount = properties["CycleCount"] as? Int
        let designCapacity = (properties["DesignCapacity"] as? Int) ?? (batteryData?["DesignCapacity"] as? Int)
        let rawMaxCapacity = (properties["AppleRawMaxCapacity"] as? Int) ?? (batteryData?["AppleRawMaxCapacity"] as? Int)
        let rawCurrentCapacity = (properties["AppleRawCurrentCapacity"] as? Int) ?? (batteryData?["AppleRawCurrentCapacity"] as? Int)
        let reportedMaxCapacity = properties["MaxCapacity"] as? Int

        let healthPercent: Int?
        if let maxCap = reportedMaxCapacity, (1...100).contains(maxCap) {
            healthPercent = maxCap
        } else if let rawMax = rawMaxCapacity, let design = designCapacity, design > 0 {
            healthPercent = min(Int((Double(rawMax) / Double(design) * 100.0).rounded()), 100)
        } else if let maxCap = reportedMaxCapacity, let design = designCapacity, design > 0 {
            healthPercent = min(Int((Double(maxCap) / Double(design) * 100.0).rounded()), 100)
        } else {
            healthPercent = nil
        }

        return (cycleCount, healthPercent, rawCurrentCapacity, rawMaxCapacity)
    }
}

/// Weak wrapper passed to the C IOKit callback to avoid retain cycles.
private final class BatteryMonitorBox {
    weak var monitor: BatteryMonitor?

    init(monitor: BatteryMonitor) {
        self.monitor = monitor
    }
}
#endif
