#if os(macOS)
import AppKit
import Darwin
import Foundation
import IOKit.pwr_mgt
import Observation
import UniformTypeIdentifiers

/// Represents an app currently consuming significant energy.
struct EnergyAppItem: Identifiable, Equatable {
    let id: String
    let name: String
    let bundleURL: URL?
    let pid: pid_t
    let icon: NSImage
    /// Relative energy rate score (watts when hardware energy counters are available, otherwise scaled CPU + wakeup score).
    let score: Double

    static func == (lhs: EnergyAppItem, rhs: EnergyAppItem) -> Bool {
        lhs.id == rhs.id && lhs.name == rhs.name && lhs.pid == rhs.pid && abs(lhs.score - rhs.score) < 0.05
    }
}

/// Samples per-process energy counters via `libproc` (`proc_pid_rusage` with `RUSAGE_INFO_V6`),
/// rolls helper/child processes up into their owning `.app` bundle, and exposes the top
/// consumers for the "Using Significant Energy" section.
///
/// Requires App Sandbox to be disabled (`ENABLE_APP_SANDBOX = NO`) to inspect other
/// same-user processes.
@Observable
@MainActor
final class EnergyMonitor {
    private(set) var significantApps: [EnergyAppItem] = []

    @ObservationIgnored
    private var previousSamples: [pid_t: ProcessSample] = [:]
    @ObservationIgnored
    private var previousTimestamp: CFAbsoluteTime = 0
    @ObservationIgnored
    private var monitoringTask: Task<Void, Never>?

    private let ownPID = getpid()
    private let maxDisplayedApps = 5
    private let samplingIntervalSeconds: Double = 3.5

    // Thresholds tuned to match macOS's "Using Significant Energy" feel without noisy idle apps.
    // On Apple Silicon where ri_energy_nj deltas are available, score is in watts (e.g., >= 0.35 W).
    // Fallback score combines CPU % + weighted wakeups (e.g., >= 8.0).
    private let wattsThreshold: Double = 0.35
    private let fallbackThreshold: Double = 8.0

    private let timebaseNumerator: UInt64
    private let timebaseDenominator: UInt64

    init() {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        timebaseNumerator = UInt64(max(info.numer, 1))
        timebaseDenominator = UInt64(max(info.denom, 1))

        startMonitoring()
    }

    deinit {
        monitoringTask?.cancel()
    }

    /// Preview helper displaying sample apps matching the native macOS Battery menu layout.
    static func preview() -> EnergyMonitor {
        let monitor = EnergyMonitor()
        monitor.monitoringTask?.cancel()
        monitor.significantApps = [
            EnergyAppItem(
                id: "com.apple.dt.Xcode",
                name: "Xcode",
                bundleURL: nil,
                pid: 1001,
                icon: NSWorkspace.shared.icon(for: .applicationBundle),
                score: 2.4
            ),
            EnergyAppItem(
                id: "com.hnc.Discord",
                name: "Discord",
                bundleURL: nil,
                pid: 1002,
                icon: NSWorkspace.shared.icon(for: .applicationBundle),
                score: 1.1
            )
        ]
        return monitor
    }

    /// Forces an immediate sample refresh if enough time has elapsed since the previous snapshot.
    func refreshIfNeeded() {
        let now = CFAbsoluteTimeGetCurrent()
        if previousTimestamp == 0 || (now - previousTimestamp) >= 1.2 {
            sampleNow()
        }
    }

    private func startMonitoring() {
        // Take an immediate baseline sample, then a quick follow-up so the menu populates fast.
        sampleNow()
        monitoringTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.4))
            while !Task.isCancelled {
                await MainActor.run {
                    self?.sampleNow()
                }
                let interval = await MainActor.run { self?.samplingIntervalSeconds ?? 3.5 }
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    private func sampleNow() {
        let now = CFAbsoluteTimeGetCurrent()
        let elapsed = previousTimestamp > 0 ? (now - previousTimestamp) : 0
        let currentSamples = readAllProcessSamples()

        guard elapsed >= 0.4, !previousSamples.isEmpty else {
            previousSamples = currentSamples
            previousTimestamp = now
            return
        }

        // Index running GUI apps by bundle path and PID for fast child/helper attribution.
        let runningApps = NSWorkspace.shared.runningApplications
        var appByPID: [pid_t: NSRunningApplication] = [:]
        var appByBundlePath: [(path: String, app: NSRunningApplication)] = []

        for app in runningApps {
            let pid = app.processIdentifier
            if pid == ownPID { continue }
            appByPID[pid] = app
            if let url = app.bundleURL, app.activationPolicy == .regular {
                let path = url.standardizedFileURL.path
                appByBundlePath.append((path: path, app: app))
            }
        }
        // Sort longest bundle path first so nested .app helpers match their closest owning bundle.
        appByBundlePath.sort { $0.path.count > $1.path.count }

        // Accumulate deltas per owning app bundle ID.
        var totals: [String: (app: NSRunningApplication, watts: Double, fallbackScore: Double, usedHardwareEnergy: Bool)] = [:]
        var parentCache: [pid_t: pid_t] = [:]

        for (pid, sample) in currentSamples {
            if pid == ownPID { continue }
            guard let prev = previousSamples[pid] else { continue }

            let energyDeltaNJ: UInt64 = sample.energyNJ >= prev.energyNJ
                ? (sample.energyNJ - prev.energyNJ)
                : 0
            let cpuDeltaMach: UInt64 = sample.cpuTimeMach >= prev.cpuTimeMach
                ? (sample.cpuTimeMach - prev.cpuTimeMach)
                : 0
            let wakeupDelta: UInt64 = sample.wakeups >= prev.wakeups
                ? (sample.wakeups - prev.wakeups)
                : 0

            let watts = (Double(energyDeltaNJ) / 1_000_000_000.0) / elapsed
            let cpuSeconds = (Double(cpuDeltaMach) * Double(timebaseNumerator) / Double(timebaseDenominator)) / 1_000_000_000.0
            let cpuPercent = (cpuSeconds / elapsed) * 100.0
            let wakeupsPerSec = Double(wakeupDelta) / elapsed
            let fallbackScore = cpuPercent + (wakeupsPerSec * 0.08)

            // Skip completely idle processes.
            if watts < 0.02 && fallbackScore < 0.5 {
                continue
            }

            guard let owner = resolveOwningApp(
                for: pid,
                executablePath: sample.path,
                appByPID: appByPID,
                appByBundlePath: appByBundlePath,
                parentCache: &parentCache
            ) else {
                continue
            }

            guard owner.processIdentifier != ownPID,
                  let key = owner.bundleIdentifier ?? owner.bundleURL?.path ?? owner.localizedName else {
                continue
            }

            var entry = totals[key] ?? (app: owner, watts: 0, fallbackScore: 0, usedHardwareEnergy: false)
            entry.watts += watts
            entry.fallbackScore += fallbackScore
            if sample.energyNJ > 0 {
                entry.usedHardwareEnergy = true
            }
            totals[key] = entry
        }

        // Supplement with apps actively holding display/system sleep assertions if needed.
        let assertionPIDs = readPowerAssertionPIDs()

        let hasHardwareEnergy = totals.values.contains { $0.usedHardwareEnergy && $0.watts > 0 }
        var ranked: [EnergyAppItem] = []

        for (key, entry) in totals {
            let name = entry.app.localizedName ?? entry.app.bundleURL?.deletingPathExtension().lastPathComponent ?? key
            let icon = entry.app.icon ?? NSWorkspace.shared.icon(for: .applicationBundle)

            let qualifies: Bool
            let displayScore: Double
            if hasHardwareEnergy && entry.usedHardwareEnergy {
                qualifies = entry.watts >= wattsThreshold
                displayScore = entry.watts
            } else {
                qualifies = entry.fallbackScore >= fallbackThreshold
                displayScore = entry.fallbackScore
            }

            // Include apps holding strong sleep/display assertions if they are also somewhat active.
            let holdsAssertion = assertionPIDs.contains(entry.app.processIdentifier) && entry.fallbackScore >= 2.0
            if qualifies || holdsAssertion {
                ranked.append(EnergyAppItem(
                    id: key,
                    name: name,
                    bundleURL: entry.app.bundleURL,
                    pid: entry.app.processIdentifier,
                    icon: icon,
                    score: displayScore
                ))
            }
        }

        ranked.sort { $0.score > $1.score }
        significantApps = Array(ranked.prefix(maxDisplayedApps))

        previousSamples = currentSamples
        previousTimestamp = now
    }

    private func readAllProcessSamples() -> [pid_t: ProcessSample] {
        let estimatedCount = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard estimatedCount > 0 else { return [:] }

        let bufferCount = Int(estimatedCount) + 64
        var pids = [pid_t](repeating: 0, count: bufferCount)
        let bytesWritten = proc_listpids(
            UInt32(PROC_ALL_PIDS),
            0,
            &pids,
            Int32(bufferCount * MemoryLayout<pid_t>.stride)
        )
        guard bytesWritten > 0 else { return [:] }

        let pidCount = Int(bytesWritten) / MemoryLayout<pid_t>.stride
        var samples: [pid_t: ProcessSample] = [:]
        samples.reserveCapacity(pidCount)

        for index in 0..<pidCount {
            let pid = pids[index]
            guard pid > 0 else { continue }

            var usage = rusage_info_v6()
            let result = withUnsafeMutablePointer(to: &usage) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rusagePtr in
                    proc_pid_rusage(pid, RUSAGE_INFO_V6, rusagePtr)
                }
            }
            guard result == 0 else { continue }

            var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
            let pathLen = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
            let path = pathLen > 0 ? String(cString: pathBuffer) : ""

            samples[pid] = ProcessSample(
                energyNJ: usage.ri_energy_nj,
                cpuTimeMach: usage.ri_user_time &+ usage.ri_system_time,
                wakeups: usage.ri_pkg_idle_wkups &+ usage.ri_interrupt_wkups,
                path: path
            )
        }

        return samples
    }

    private func resolveOwningApp(
        for pid: pid_t,
        executablePath: String,
        appByPID: [pid_t: NSRunningApplication],
        appByBundlePath: [(path: String, app: NSRunningApplication)],
        parentCache: inout [pid_t: pid_t]
    ) -> NSRunningApplication? {
        if let app = appByPID[pid], app.activationPolicy == .regular {
            return app
        }

        // Match helper binaries nested inside an app bundle (e.g., Electron/Xcode/Chrome helpers).
        if !executablePath.isEmpty {
            for candidate in appByBundlePath {
                if executablePath.hasPrefix(candidate.path + "/") {
                    return candidate.app
                }
            }
        }

        // Walk parent PID chain up to find the owning GUI application.
        var currentPID = pid
        for _ in 0..<6 {
            let parentPID: pid_t
            if let cached = parentCache[currentPID] {
                parentPID = cached
            } else {
                var bsdInfo = proc_bsdinfo()
                let size = MemoryLayout<proc_bsdinfo>.stride
                let read = proc_pidinfo(currentPID, PROC_PIDTBSDINFO, 0, &bsdInfo, Int32(size))
                parentPID = (read == size) ? pid_t(bsdInfo.pbi_ppid) : 0
                parentCache[currentPID] = parentPID
            }

            if parentPID <= 1 || parentPID == currentPID {
                break
            }
            if let app = appByPID[parentPID], app.activationPolicy == .regular {
                return app
            }
            currentPID = parentPID
        }

        return nil
    }

    private func readPowerAssertionPIDs() -> Set<pid_t> {
        var assertionsRef: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&assertionsRef) == kIOReturnSuccess,
              let dict = assertionsRef?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else {
            return []
        }

        var result: Set<pid_t> = []
        for (pidNum, assertions) in dict {
            let hasPreventSleep = assertions.contains { assertion in
                let type = assertion[kIOPMAssertionTypeKey] as? String ?? ""
                return type == kIOPMAssertPreventUserIdleDisplaySleep
                    || type == kIOPMAssertPreventUserIdleSystemSleep
                    || type == "PreventUserIdleDisplaySleep"
                    || type == "PreventUserIdleSystemSleep"
            }
            if hasPreventSleep {
                result.insert(pid_t(pidNum.int32Value))
            }
        }
        return result
    }
}

private struct ProcessSample {
    let energyNJ: UInt64
    let cpuTimeMach: UInt64
    let wakeups: UInt64
    let path: String
}
#endif
