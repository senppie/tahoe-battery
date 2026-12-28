import SwiftUI

@main
struct TahoeBatteryApp: App {
    #if os(macOS)
    @State private var batteryMonitor = BatteryMonitor()
    @State private var energyMonitor = EnergyMonitor()
    @State private var powerControls = PowerControlsManager()
    @State private var loginItemManager = LoginItemManager()

    var body: some Scene {
        MenuBarExtra {
            BatteryMenuView(
                monitor: batteryMonitor,
                energyMonitor: energyMonitor,
                powerControls: powerControls,
                loginItemManager: loginItemManager
            )
        } label: {
            MenuBarBatteryLabel(state: batteryMonitor.state)
        }
        .menuBarExtraStyle(.window)
    }
    #else
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
    #endif
}

#if os(macOS)
private struct MenuBarBatteryLabel: View {
    let state: BatteryState

    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("showPercentage") private var showPercentage = true
    @AppStorage("percentagePlacement") private var percentagePlacementRaw = PercentagePlacement.leading.rawValue
    @AppStorage("useStatusColors") private var useStatusColors = true

    private var placement: PercentagePlacement {
        PercentagePlacement(rawValue: percentagePlacementRaw) ?? .leading
    }

    var body: some View {
        let image = TahoeBatteryIconRenderer.makeMenuBarImage(
            for: state,
            showPercentage: showPercentage,
            placement: placement,
            useStatusColors: useStatusColors,
            isDarkMenuBar: colorScheme == .dark
        )
        Image(nsImage: image)
            .accessibilityLabel(state.accessibilitySummary)
    }
}
#endif
