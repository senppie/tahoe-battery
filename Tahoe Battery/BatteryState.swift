import Foundation

/// A snapshot of the Mac's current battery and power state.
struct BatteryState: Equatable, Sendable {
    enum PowerSource: Equatable, Sendable {
        case battery
        case acPower
        case ups
        case unknown
    }

    enum IconTone: Equatable, Sendable {
        /// Standard monochrome template glyph matching light and dark menu bars.
        case normal
        /// Yellow fill when Low Power Mode is active (takes priority over low battery red).
        case lowPowerMode
        /// Red fill when battery charge is critically low on battery power.
        case lowBattery
        /// Outline with a slash when no internal battery is present.
        case noBattery
    }

    enum SymbolOverlay: Equatable, Sendable {
        case none
        case chargingBolt
        case pluggedIn
    }

    let hasBattery: Bool
    let percentage: Int
    let powerSource: PowerSource
    let isCharging: Bool
    let isCharged: Bool
    let timeToEmptyMinutes: Int?
    let timeToFullMinutes: Int?
    let isLowPowerModeEnabled: Bool
    let cycleCount: Int?
    let healthPercent: Int?
    let adapterWatts: Int?
    let currentCapacityMAh: Int?
    let maxCapacityMAh: Int?

    /// Threshold below or equal to which the battery icon turns red on battery power.
    static let lowBatteryThreshold = 20

    /// Placeholder snapshot shown before the first hardware read or on desktops without a battery.
    static let unavailable = BatteryState(
        hasBattery: false,
        percentage: 0,
        powerSource: .acPower,
        isCharging: false,
        isCharged: false,
        timeToEmptyMinutes: nil,
        timeToFullMinutes: nil,
        isLowPowerModeEnabled: false,
        cycleCount: nil,
        healthPercent: nil,
        adapterWatts: nil,
        currentCapacityMAh: nil,
        maxCapacityMAh: nil
    )

    /// Sample snapshot for SwiftUI previews.
    static let preview = BatteryState(
        hasBattery: true,
        percentage: 78,
        powerSource: .battery,
        isCharging: false,
        isCharged: false,
        timeToEmptyMinutes: 312,
        timeToFullMinutes: nil,
        isLowPowerModeEnabled: false,
        cycleCount: 64,
        healthPercent: 98,
        adapterWatts: nil,
        currentCapacityMAh: 3990,
        maxCapacityMAh: 5143
    )

    var clampedPercentage: Int {
        min(max(percentage, 0), 100)
    }

    /// True when connected to external power while paused below 100% (e.g., Charge Limit or Optimized Charging).
    var isChargingOnHold: Bool {
        hasBattery && powerSource == .acPower && !isCharging && !isCharged && clampedPercentage < 100
    }

    /// Resolves the macOS 26 Tahoe battery color priority:
    /// noBattery → Low Power Mode (yellow) → Low Battery (red) → Normal (monochrome).
    var iconTone: IconTone {
        guard hasBattery else { return .noBattery }
        if isLowPowerModeEnabled {
            return .lowPowerMode
        }
        if powerSource == .battery && clampedPercentage <= Self.lowBatteryThreshold {
            return .lowBattery
        }
        return .normal
    }

    var symbolOverlay: SymbolOverlay {
        guard hasBattery else { return .none }
        if isCharging {
            return .chargingBolt
        }
        if powerSource == .acPower {
            return .pluggedIn
        }
        return .none
    }

    var powerSourceDescription: String {
        switch powerSource {
        case .battery:
            return "Power Source: Battery"
        case .acPower:
            return "Power Source: Power Adapter"
        case .ups:
            return "Power Source: UPS"
        case .unknown:
            return "Power Source: Unknown"
        }
    }

    var statusDescription: String {
        guard hasBattery else {
            return "No Battery Available"
        }
        if isCharging {
            if let minutes = timeToFullMinutes, minutes > 0 {
                return "\(Self.formatDuration(minutes: minutes)) Until Full"
            }
            return "Charging"
        }
        if powerSource == .acPower {
            if isCharged || clampedPercentage >= 100 {
                return "Fully Charged"
            }
            return "Charging On Hold"
        }
        if powerSource == .battery {
            if let minutes = timeToEmptyMinutes, minutes > 0 {
                return "\(Self.formatDuration(minutes: minutes)) Remaining"
            }
            return "Calculating Time Remaining…"
        }
        return "On Battery"
    }

    var accessibilitySummary: String {
        guard hasBattery else {
            return "Battery unavailable"
        }
        var parts = ["Battery \(clampedPercentage) percent"]
        if isCharging {
            parts.append("charging")
        } else if powerSource == .acPower {
            parts.append(isCharged ? "fully charged" : "plugged in, not charging")
        }
        if isLowPowerModeEnabled {
            parts.append("Low Power Mode")
        }
        return parts.joined(separator: ", ")
    }

    /// Compact label + value pair for the right side of the battery metrics card.
    var timeMetric: (title: String, value: String) {
        guard hasBattery else {
            return ("Status", "—")
        }
        if isCharging {
            if let minutes = timeToFullMinutes, minutes > 0 {
                return ("Until Full", Self.formatDuration(minutes: minutes))
            }
            return ("Status", "Charging")
        }
        if powerSource == .acPower {
            if isCharged || clampedPercentage >= 100 {
                return ("Status", "Full")
            }
            return ("Status", "On Hold")
        }
        if powerSource == .battery {
            if let minutes = timeToEmptyMinutes, minutes > 0 {
                return ("Remaining", Self.formatDuration(minutes: minutes))
            }
            return ("Remaining", "Calculating…")
        }
        return ("Status", "On Battery")
    }

    var capacityDescription: String? {
        guard hasBattery, let current = currentCapacityMAh, let max = maxCapacityMAh, max > 0 else {
            return nil
        }
        return "\(current.formatted()) / \(max.formatted()) mAh"
    }

    private static func formatDuration(minutes: Int) -> String {
        let hours = minutes / 60
        let remainingMinutes = minutes % 60
        return String(format: "%d:%02d", hours, remainingMinutes)
    }
}
