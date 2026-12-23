import Foundation
import IOKit
import CStatDeckNative

/// Energy and DVFS residency derived from IOReport. Shared by the CPU, GPU and sensor
/// collectors so there is only one subscription and one sample per tick.
public struct PowerTelemetryReading: Sendable, Hashable {
    public var cpuWatts: Measured<Double>
    public var gpuWatts: Measured<Double>
    public var aneWatts: Measured<Double>
    public var dramWatts: Measured<Double>
    /// Residency-weighted frequency per device-tree cluster letter ("P", "M", "E").
    public var clusterFrequencyMHz: [Character: Double]
    public var clusterFrequencyNote: Availability
    public var gpuFrequencyMHz: Measured<Double>

    static let unavailable = PowerTelemetryReading(
        cpuWatts: .unavailable(String(localized: "Waiting for the first energy sample.")),
        gpuWatts: .unavailable(String(localized: "Waiting for the first energy sample.")),
        aneWatts: .unavailable(String(localized: "Waiting for the first energy sample.")),
        dramWatts: .unavailable(String(localized: "Waiting for the first energy sample.")),
        clusterFrequencyMHz: [:],
        clusterFrequencyNote: .unavailable(String(localized: "Waiting for the first residency sample.")),
        gpuFrequencyMHz: .unavailable(String(localized: "Waiting for the first residency sample.")))
}

public actor PowerTelemetry {
    private var handle: NativeHandle?
    private var report: SDIOReportRef? { handle?.pointer }
    private var openAttempted = false
    private var last: PowerTelemetryReading = .unavailable
    private var lastSampleTime: Double = -1
    private var everNonZero: Set<String> = []
    private var samplesTaken = 0
    private var energyWindows: [String: EnergyWindow] = [:]
    /// Which state indices of a residency channel matter, and their names. A channel's
    /// states never change, so names are read once instead of every sample (hundreds of
    /// string conversions per sample across all cores).
    private var stateLayouts: [String: [Int32]] = [:]
    private var stateNames: [String: [String]] = [:]

    private func stateIndices(channel: CFDictionary, key: String, count: Int, keep: (String) -> Bool) -> [Int32] {
        if let cached = stateLayouts[key] { return cached }
        var indices: [Int32] = []
        var names: [String] = []
        for i in 0..<count {
            let name = sd_ioreport_state_name(channel, Int32(i))?.takeUnretainedValue() as String? ?? ""
            guard keep(name) else { continue }
            indices.append(Int32(i))
            names.append(name)
        }
        stateLayouts[key] = indices
        stateNames[key] = names
        return indices
    }
    private var cpuTables: [Int: [Double]]?     // state count → MHz table
    private var gpuTables: [Int: [Double]]?

    public init() {}

    public func reset() {
        energyWindows.removeAll()
        if let report { sd_ioreport_reset(report) }
        lastSampleTime = -1
    }

    /// Returns a reading no older than `maxAge` seconds, sampling if needed.
    /// Each IOReport sample costs ~5 ms of kernel work, so in the background readings are
    /// refreshed every 10 s; while a view showing power or frequency is open, every 2 s.
    private var interactive = false
    public func setInteractive(_ interactive: Bool) { self.interactive = interactive }

    public func reading(maxAge: Double? = nil) -> PowerTelemetryReading {
        let maxAge = maxAge ?? (interactive ? 1.8 : 9.5)
        let now = MonotonicClock.uptimeSeconds()
        if lastSampleTime >= 0, now - lastSampleTime < maxAge { return last }
        sample(now: now)
        return last
    }

    private static let unsupportedReason = String(localized: "The IOReport energy model is not available on this Mac.")

    private func sample(now: Double) {
        if report == nil, !openAttempted {
            openAttempted = true
            handle = NativeHandle(sd_ioreport_open()) { sd_ioreport_close($0) }
            loadDVFSTables()
        }
        guard let report else {
            last = PowerTelemetryReading(
                cpuWatts: .unsupported(Self.unsupportedReason), gpuWatts: .unsupported(Self.unsupportedReason),
                aneWatts: .unsupported(Self.unsupportedReason), dramWatts: .unsupported(Self.unsupportedReason),
                clusterFrequencyMHz: [:], clusterFrequencyNote: .unsupported(Self.unsupportedReason),
                gpuFrequencyMHz: .unsupported(Self.unsupportedReason))
            lastSampleTime = now
            return
        }
        var elapsed = 0.0
        guard let unmanaged = sd_ioreport_copy_delta(report, &elapsed) else {
            lastSampleTime = now
            return // first sample establishes the baseline
        }
        let channels = unmanaged.takeRetainedValue() as NSArray
        guard elapsed > 0.05 else { lastSampleTime = now; return }
        samplesTaken += 1

        var energyJoules: [String: Double] = [:]
        var clusterWeighted: [Character: (sum: Double, weight: Double)] = [:]
        var clusterStateCounts: [Character: Int] = [:]
        var gpuResidency: [Int64] = []
        var gpuStateNames: [String] = []

        for case let channel as NSDictionary in channels {
            let cf = channel as CFDictionary
            let group = sd_ioreport_channel_group(cf)?.takeUnretainedValue() as String? ?? ""
            let name = sd_ioreport_channel_name(cf)?.takeUnretainedValue() as String? ?? ""
            let format = sd_ioreport_channel_format(cf)
            if group == "Energy Model", format == 1 {
                let unit = sd_ioreport_channel_unit(cf)?.takeUnretainedValue() as String? ?? ""
                let raw = Double(sd_ioreport_simple_value(cf))
                let scale: Double = switch unit {
                case "mJ": 1e-3
                case "uJ": 1e-6
                case "nJ": 1e-9
                default: 0
                }
                guard scale > 0 else { continue }
                energyJoules[name, default: 0] += raw * scale
            } else if group == "CPU Stats", format == 2, let letter = name.first, name.contains("CPU") {
                let count = Int(sd_ioreport_state_count(cf))
                let vStates = stateIndices(channel: cf, key: "cpu|\(name)|\(count)", count: count) { $0.hasPrefix("V") }
                let activeStates = vStates.indices.map { (index: $0, residency: Double(sd_ioreport_state_residency(cf, vStates[$0]))) }
                let vIndex = vStates.count
                clusterStateCounts[letter] = vIndex
                guard let table = cpuTables?[vIndex], table.count == vIndex else { continue }
                for state in activeStates where state.residency > 0 {
                    clusterWeighted[letter, default: (0, 0)].sum += table[state.index] * state.residency
                    clusterWeighted[letter, default: (0, 0)].weight += state.residency
                }
            } else if group == "GPU Stats", format == 2, name == "GPUPH" {
                let count = Int(sd_ioreport_state_count(cf))
                let key = "gpu|\(count)"
                let active = stateIndices(channel: cf, key: key, count: count) { $0 != "OFF" && $0 != "IDLE" && $0 != "DOWN" }
                gpuStateNames.append(contentsOf: stateNames[key] ?? [])
                for i in active { gpuResidency.append(sd_ioreport_state_residency(cf, i)) }
            }
        }

        func watts(_ keys: [String], prefix: String? = nil, label: String) -> Measured<Double> {
            var joules = 0.0
            var found = false
            for (name, value) in energyJoules where keys.contains(name) || (prefix.map { name.hasPrefix($0) && !name.contains("_") && !name.contains("SRAM") } ?? false) {
                joules += value
                found = true
            }
            guard found else {
                return .unsupported(String(localized: "This Mac's energy model does not publish \(label) energy."))
            }
            if joules > 0 { everNonZero.insert(label) }
            // Some energy channels are published in bursts, so a single short delta can read
            // zero or overshoot. Average over a rolling window of about 12 seconds instead.
            var window = energyWindows[label] ?? EnergyWindow()
            window.add(joules: joules, seconds: elapsed)
            energyWindows[label] = window
            if !everNonZero.contains(label) {
                return samplesTaken < 3
                    ? .unavailable(String(localized: "Waiting for \(label) energy to be reported."))
                    : .unavailable(String(localized: "This Mac hasn't reported any \(label) energy yet. On some Macs the energy model only publishes it in bursts or under load."))
            }
            return Measured(window.watts, .estimated(String(localized: "Modelled by macOS from IOReport energy counters, averaged over about 12 seconds.")))
        }

        let cpu = watts(["CPU Energy"], label: "CPU")
        let gpu = watts(["GPU Energy"], label: "GPU")
        let ane = watts([], prefix: "ANE", label: "Neural Engine")
        let dram = watts([], prefix: "DRAM", label: "memory")

        var freqs: [Character: Double] = [:]
        for (letter, value) in clusterWeighted where value.weight > 0 {
            freqs[letter] = value.sum / value.weight
        }
        let freqNote: Availability
        if cpuTables == nil || cpuTables!.isEmpty {
            freqNote = .unsupported(String(localized: "No validated frequency table was found for this chip."))
        } else if freqs.isEmpty && !clusterStateCounts.isEmpty {
            let matched = clusterStateCounts.values.contains { cpuTables?[$0] != nil }
            freqNote = matched
                ? .unavailable(String(localized: "Cores were idle for the whole sample."))
                : .unsupported(String(localized: "The frequency table does not match this chip's performance states."))
        } else {
            freqNote = .estimated(String(localized: "Residency-weighted average of active performance states."))
        }

        var gpuFrequency: Measured<Double> = .unsupported(String(localized: "No validated GPU frequency table was found for this chip."))
        if let table = gpuTables?[gpuResidency.count], table.count == gpuResidency.count {
            let total = gpuResidency.reduce(0, +)
            if total > 0 {
                let weighted = zip(table, gpuResidency).reduce(0.0) { $0 + $1.0 * Double($1.1) }
                gpuFrequency = Measured(weighted / Double(total), .estimated(String(localized: "Residency-weighted average of active GPU performance states.")))
            } else {
                gpuFrequency = .unavailable(String(localized: "The GPU was idle for the whole sample."))
            }
        }

        last = PowerTelemetryReading(cpuWatts: cpu, gpuWatts: gpu, aneWatts: ane, dramWatts: dram,
                                     clusterFrequencyMHz: freqs, clusterFrequencyNote: freqNote,
                                     gpuFrequencyMHz: gpuFrequency)
        lastSampleTime = now
    }

    /// Reads DVFS tables from the power manager's device-tree node. A table is accepted
    /// only when its entry count is unique (or identical across candidates) and all values
    /// are within a plausible, monotonically increasing frequency range.
    private func loadDVFSTables() {
        guard let pmgr = findPMGR() else { cpuTables = [:]; gpuTables = [:]; return }
        defer { IOObjectRelease(pmgr) }
        guard let props = IORegistry.properties(of: pmgr) else { cpuTables = [:]; gpuTables = [:]; return }
        var cpuCandidates: [Int: [[Double]]] = [:]
        var gpuCandidates: [Int: [[Double]]] = [:]
        for (key, value) in props where key.hasPrefix("voltage-states") {
            guard let data = value as? Data, data.count >= 16, data.count % 8 == 0 else { continue }
            let raw: [UInt32] = data.withUnsafeBytes { buffer in
                stride(from: 0, to: data.count, by: 8).map { buffer.loadUnaligned(fromByteOffset: $0, as: UInt32.self) }
            }
            if key.hasSuffix("-sram") {
                // CPU clusters: kHz.
                let mhz = raw.map { Double($0) / 1000 }
                if mhz.allSatisfy({ (400...6500).contains($0) }), zip(mhz, mhz.dropFirst()).allSatisfy({ $0 <= $1 }) {
                    cpuCandidates[mhz.count, default: []].append(mhz)
                }
            } else {
                // GPU: Hz, first entry may be an "off" placeholder of zero.
                let mhz = raw.filter { $0 != 0 }.map { Double($0) / 1_000_000 }
                if mhz.count >= 3, mhz.allSatisfy({ (100...3000).contains($0) }), zip(mhz, mhz.dropFirst()).allSatisfy({ $0 <= $1 }) {
                    gpuCandidates[mhz.count, default: []].append(mhz)
                }
            }
        }
        func unique(_ candidates: [Int: [[Double]]]) -> [Int: [Double]] {
            var result: [Int: [Double]] = [:]
            for (count, tables) in candidates where Set(tables.map { $0.map { Int($0) } }).count == 1 {
                result[count] = tables[0]
            }
            return result
        }
        cpuTables = unique(cpuCandidates)
        gpuTables = unique(gpuCandidates)
    }

    private func findPMGR() -> io_registry_entry_t? {
        var found: io_registry_entry_t?
        IORegistry.forEachService(matching: IOServiceNameMatching("pmgr")) { service in
            if found == nil { IOObjectRetain(service); found = service }
        }
        if found != nil { return found }
        if let arm = IORegistry.deviceTreeEntry(path: "/arm-io/pmgr") { return arm }
        return nil
    }
}

/// Rolling energy accumulator: average power over the most recent ~12 seconds.
struct EnergyWindow: Sendable {
    private var entries: [(joules: Double, seconds: Double)] = []
    var span: Double = 12

    mutating func add(joules: Double, seconds: Double) {
        guard seconds > 0, joules.isFinite, joules >= 0 else { return }
        entries.append((joules, seconds))
        var total = entries.reduce(0) { $0 + $1.seconds }
        while total > span, entries.count > 1 {
            total -= entries.removeFirst().seconds
        }
    }

    var watts: Double {
        let seconds = entries.reduce(0) { $0 + $1.seconds }
        return seconds > 0 ? entries.reduce(0) { $0 + $1.joules } / seconds : 0
    }
}
