#if os(macOS)
import AppKit
import SwiftUI

/// Native macOS-style battery dropdown with:
/// 1. Header, mAh capacity, power source, and Health/Cycles | Time Remaining metrics card
/// 2. Using Significant Energy list
/// 3. Low Power Mode card (matching the settings card style)
/// 4. Advanced Options drawer (Display, Charging, Startup) behind the gear button
/// 5. Battery Settings, Menu Bar Settings, and Quit actions
struct BatteryMenuView: View {
    let monitor: BatteryMonitor
    let energyMonitor: EnergyMonitor
    let powerControls: PowerControlsManager
    let loginItemManager: LoginItemManager

    @AppStorage("showPercentage") private var showPercentage = true
    @AppStorage("percentagePlacement") private var percentagePlacementRaw = PercentagePlacement.leading.rawValue
    @AppStorage("useStatusColors") private var useStatusColors = true

    @State private var showOptions = false
    @State private var hoveredRow: String?
    @State private var sliderChargeLimit: Double = 100
    @State private var isDraggingLimit = false

    init(
        monitor: BatteryMonitor,
        energyMonitor: EnergyMonitor,
        powerControls: PowerControlsManager,
        loginItemManager: LoginItemManager,
        initiallyShowingOptions: Bool = false
    ) {
        self.monitor = monitor
        self.energyMonitor = energyMonitor
        self.powerControls = powerControls
        self.loginItemManager = loginItemManager
        self._showOptions = State(initialValue: initiallyShowingOptions)
        self._sliderChargeLimit = State(initialValue: Double(powerControls.chargeLimit))
    }

    private var battery: BatteryState {
        monitor.state
    }

    private var chargeLimitRange: ClosedRange<Double> {
        let minLimit = Double(powerControls.availableChargeLimits.min() ?? 80)
        let maxLimit = Double(powerControls.availableChargeLimits.max() ?? 100)
        return minLimit...max(maxLimit, minLimit + 5)
    }

    private var chargeLimitStep: Double {
        let sorted = powerControls.availableChargeLimits.sorted()
        guard sorted.count >= 2 else { return 5 }
        let step = sorted[1] - sorted[0]
        return Double(max(step, 1))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerSection
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, 10)

            menuDivider

            significantEnergySection
                .padding(.vertical, 8)

            menuDivider

            lowPowerSection
                .padding(.horizontal, 14)
                .padding(.vertical, 9)

            if showOptions {
                menuDivider

                advancedOptionsSection
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            menuDivider

            VStack(alignment: .leading, spacing: 1) {
                actionRow(id: "battery-settings", title: "Battery Settings…") {
                    openSystemSettings(pane: "com.apple.Battery-Settings.extension")
                }
                actionRow(id: "menubar-settings", title: "Menu Bar Settings…") {
                    openSystemSettings(pane: "com.apple.ControlCenter-Settings.extension")
                }
                actionRow(id: "quit", title: "Quit Tahoe Battery", shortcut: "⌘Q") {
                    NSApplication.shared.terminate(nil)
                }
                .keyboardShortcut("q", modifiers: .command)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
        }
        .frame(width: 276)
        .onAppear {
            monitor.refresh()
            energyMonitor.refreshIfNeeded()
            powerControls.refresh()
            loginItemManager.refresh()
            sliderChargeLimit = Double(powerControls.chargeLimit)
        }
        .onChange(of: powerControls.chargeLimit) { _, newValue in
            if !isDraggingLimit {
                sliderChargeLimit = Double(newValue)
            }
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 6) {
                Text("Battery")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)

                Spacer()

                if battery.hasBattery {
                    Text("\(battery.clampedPercentage)%")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        showOptions.toggle()
                    }
                } label: {
                    Image(systemName: showOptions ? "gearshape.fill" : "gearshape")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(showOptions ? .primary : .secondary)
                        .frame(width: 20, height: 20)
                        .background(
                            (hoveredRow == "options" || showOptions)
                                ? Color.primary.opacity(0.09)
                                : Color.clear,
                            in: RoundedRectangle(cornerRadius: 5)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
                .help("Advanced Options")
                .accessibilityLabel("Advanced Options")
                .onHover { isHovering in
                    hoveredRow = isHovering ? "options" : (hoveredRow == "options" ? nil : hoveredRow)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                if let capacity = battery.capacityDescription {
                    Text(capacity)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                HStack(spacing: 6) {
                    Text(battery.powerSourceDescription)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(.secondary)

                    if battery.isLowPowerModeEnabled {
                        Text("Low Power Mode")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.black.opacity(0.85))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.yellow, in: Capsule())
                    }
                }
            }

            if battery.hasBattery {
                detailsCard
                    .padding(.top, 5)
            }
        }
    }

    private var detailsCard: some View {
        let timeMetric = battery.timeMetric
        return HStack(spacing: 12) {
            HStack(spacing: 16) {
                if let health = battery.healthPercent {
                    detailMetric(title: "Health", value: "\(health)%")
                }
                if let cycles = battery.cycleCount {
                    detailMetric(title: "Cycles", value: "\(cycles)")
                }
                if let watts = battery.adapterWatts {
                    detailMetric(title: "Adapter", value: "\(watts)W")
                }
            }

            Spacer(minLength: 0)

            if battery.healthPercent != nil || battery.cycleCount != nil || battery.adapterWatts != nil {
                Divider()
                    .frame(height: 24)
            }

            detailMetric(title: timeMetric.title, value: timeMetric.value)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 10)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }

    private func detailMetric(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Text(value)
                .font(.caption.weight(.medium))
                .monospacedDigit()
        }
    }

    /// Categorized Advanced Options revealed by the gear icon: Display, Charging, and Startup.
    private var advancedOptionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            settingsGroup("Display") {
                switchRow("Show Percentage", isOn: $showPercentage)

                if showPercentage {
                    HStack {
                        Text("Position")
                            .font(.system(size: 12))
                        Spacer()
                        Picker("Percentage Position", selection: $percentagePlacementRaw) {
                            ForEach(PercentagePlacement.allCases) { option in
                                Text(option.label).tag(option.rawValue)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .controlSize(.mini)
                        .fixedSize()
                    }
                }

                switchRow("Status Colors", isOn: $useStatusColors)
            }

            if powerControls.isChargeLimitSupported || powerControls.isOptimizedChargingSupported {
                settingsGroup("Charging") {
                    if powerControls.isChargeLimitSupported {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Charge Limit")
                                    .font(.system(size: 12))
                                Spacer()
                                Text("\(Int(sliderChargeLimit.rounded()))%")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }

                            Slider(
                                value: $sliderChargeLimit,
                                in: chargeLimitRange,
                                step: chargeLimitStep
                            ) { editing in
                                isDraggingLimit = editing
                                if !editing {
                                    powerControls.setChargeLimit(Int(sliderChargeLimit.rounded()))
                                }
                            }
                            .controlSize(.small)

                            HStack {
                                Text("\(Int(chargeLimitRange.lowerBound))%")
                                Spacer()
                                Text("\(Int(chargeLimitRange.upperBound))%")
                            }
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                            .monospacedDigit()
                        }
                    }

                    if powerControls.isOptimizedChargingSupported {
                        switchRow(
                            "Optimized Battery Charging",
                            isOn: Binding(
                                get: { powerControls.isOptimizedChargingEnabled },
                                set: { powerControls.setOptimizedChargingEnabled($0) }
                            )
                        )
                    }

                    if let error = powerControls.lastError {
                        Text(error)
                            .font(.system(size: 10))
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            settingsGroup("Startup") {
                switchRow(
                    "Launch at Login",
                    isOn: Binding(
                        get: { loginItemManager.isEnabled },
                        set: { loginItemManager.setEnabled($0) }
                    )
                )

                if let error = loginItemManager.lastError {
                    Text(error)
                        .font(.system(size: 10))
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func settingsGroup<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .tracking(0.3)

            VStack(alignment: .leading, spacing: 7) {
                content()
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private var significantEnergySection: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Using Significant Energy")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.bottom, 2)

            if energyMonitor.significantApps.isEmpty {
                Text("No Apps Using Significant Energy")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 3)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(energyMonitor.significantApps) { app in
                        energyAppRow(app)
                    }
                }
                .padding(.horizontal, 6)
            }
        }
    }

    private var lowPowerSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Low Power Mode")
                    .font(.system(size: 12))
                if powerControls.isUpdatingLowPowerMode {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.75)
                }
                Spacer()
                Toggle(
                    "Low Power Mode",
                    isOn: Binding(
                        get: { battery.isLowPowerModeEnabled },
                        set: { newValue in
                            powerControls.setLowPowerMode(newValue) {
                                monitor.refresh()
                            }
                        }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .disabled(powerControls.isUpdatingLowPowerMode)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))

            if !showOptions, let error = powerControls.lastError {
                Text(error)
                    .font(.system(size: 10))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func energyAppRow(_ app: EnergyAppItem) -> some View {
        let rowID = "app-\(app.id)"
        let isHovered = hoveredRow == rowID
        return Button {
            activateApp(app)
        } label: {
            HStack(spacing: 8) {
                Image(nsImage: app.icon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 18, height: 18)

                Text(app.name)
                    .font(.system(size: 13))
                    .foregroundStyle(isHovered ? Color.white : Color.primary)
                    .lineLimit(1)

                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                isHovered ? Color.accentColor : Color.clear,
                in: RoundedRectangle(cornerRadius: 6)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .onHover { isHovering in
            hoveredRow = isHovering ? rowID : (hoveredRow == rowID ? nil : hoveredRow)
        }
    }

    private var menuDivider: some View {
        Divider()
            .padding(.horizontal, 12)
    }

    private func switchRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 12))
            Spacer()
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
    }

    private func actionRow(
        id: String,
        title: String,
        shortcut: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        let isHovered = hoveredRow == id
        return Button(action: action) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(isHovered ? Color.white : Color.primary)
                Spacer()
                if let shortcut {
                    Text(shortcut)
                        .font(.system(size: 11))
                        .foregroundStyle(isHovered ? Color.white.opacity(0.85) : Color.secondary.opacity(0.65))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isHovered ? Color.accentColor : Color.clear,
                in: RoundedRectangle(cornerRadius: 6)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .onHover { isHovering in
            hoveredRow = isHovering ? id : (hoveredRow == id ? nil : hoveredRow)
        }
    }

    private func activateApp(_ item: EnergyAppItem) {
        if let app = NSRunningApplication(processIdentifier: item.pid) {
            app.activate()
        } else if let url = item.bundleURL {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    private func openSystemSettings(pane: String) {
        if let url = URL(string: "x-apple.systempreferences:\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}

#Preview("Main Menu") {
    BatteryMenuView(
        monitor: BatteryMonitor(),
        energyMonitor: EnergyMonitor.preview(),
        powerControls: PowerControlsManager(),
        loginItemManager: LoginItemManager(),
        initiallyShowingOptions: false
    )
}

#Preview("Advanced Options Expanded") {
    BatteryMenuView(
        monitor: BatteryMonitor(),
        energyMonitor: EnergyMonitor.preview(),
        powerControls: PowerControlsManager(),
        loginItemManager: LoginItemManager(),
        initiallyShowingOptions: true
    )
}
#endif
