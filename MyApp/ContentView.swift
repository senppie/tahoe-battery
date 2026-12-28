import SwiftUI

/// Gallery preview showing the macOS 26 Tahoe menu bar battery icon across all states.
struct ContentView: View {
    #if os(macOS)
    @Environment(\.colorScheme) private var colorScheme

    private let samples: [(title: String, state: BatteryState)] = [
        ("On Battery", .preview),
        ("Charging", BatteryState(
            hasBattery: true, percentage: 62, powerSource: .acPower,
            isCharging: true, isCharged: false, timeToEmptyMinutes: nil,
            timeToFullMinutes: 48, isLowPowerModeEnabled: false,
            cycleCount: 64, healthPercent: 98, adapterWatts: 67,
            currentCapacityMAh: 3180, maxCapacityMAh: 5143
        )),
        ("Fully Charged", BatteryState(
            hasBattery: true, percentage: 100, powerSource: .acPower,
            isCharging: false, isCharged: true, timeToEmptyMinutes: nil,
            timeToFullMinutes: nil, isLowPowerModeEnabled: false,
            cycleCount: 64, healthPercent: 98, adapterWatts: 67,
            currentCapacityMAh: 5143, maxCapacityMAh: 5143
        )),
        ("Charging On Hold", BatteryState(
            hasBattery: true, percentage: 80, powerSource: .acPower,
            isCharging: false, isCharged: false, timeToEmptyMinutes: nil,
            timeToFullMinutes: nil, isLowPowerModeEnabled: false,
            cycleCount: 64, healthPercent: 98, adapterWatts: 67,
            currentCapacityMAh: 4114, maxCapacityMAh: 5143
        )),
        ("Low Battery", BatteryState(
            hasBattery: true, percentage: 14, powerSource: .battery,
            isCharging: false, isCharged: false, timeToEmptyMinutes: 42,
            timeToFullMinutes: nil, isLowPowerModeEnabled: false,
            cycleCount: 64, healthPercent: 98, adapterWatts: nil,
            currentCapacityMAh: 720, maxCapacityMAh: 5143
        )),
        ("Low Power Mode", BatteryState(
            hasBattery: true, percentage: 46, powerSource: .battery,
            isCharging: false, isCharged: false, timeToEmptyMinutes: 215,
            timeToFullMinutes: nil, isLowPowerModeEnabled: true,
            cycleCount: 64, healthPercent: 98, adapterWatts: nil,
            currentCapacityMAh: 2365, maxCapacityMAh: 5143
        )),
        ("Low Power + Charging", BatteryState(
            hasBattery: true, percentage: 18, powerSource: .acPower,
            isCharging: true, isCharged: false, timeToEmptyMinutes: nil,
            timeToFullMinutes: 95, isLowPowerModeEnabled: true,
            cycleCount: 64, healthPercent: 98, adapterWatts: 30,
            currentCapacityMAh: 925, maxCapacityMAh: 5143
        )),
        ("No Battery", .unavailable)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tahoe Battery Menu Bar States")
                .font(.headline)

            ForEach(samples, id: \.title) { sample in
                HStack {
                    Text(sample.title)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Image(nsImage: TahoeBatteryIconRenderer.makeMenuBarImage(
                        for: sample.state,
                        showPercentage: true,
                        placement: .leading,
                        useStatusColors: true,
                        isDarkMenuBar: colorScheme == .dark
                    ))
                }
                .padding(.vertical, 2)
            }
        }
        .padding(20)
        .frame(width: 300)
    }
    #else
    var body: some View {
        ContentUnavailableView(
            "macOS Menu Bar Utility",
            systemImage: "battery.100percent",
            description: Text("Tahoe Battery runs in the macOS menu bar to bring back the classic macOS 26 battery indicator.")
        )
    }
    #endif
}

#Preview {
    ContentView()
}
