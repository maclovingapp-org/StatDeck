import Foundation
import StatDeckCore
import SwiftUI

/// Turns live measurements into the Overview's plain-language narrative.
@MainActor
struct HealthSummary {
    enum Level: Int, Comparable {
        case calm, attention, warning
        static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
        var color: Color { self == .calm ? Palette.green : (self == .attention ? Palette.orange : Palette.red) }
        var symbol: String { self == .calm ? "checkmark.seal" : (self == .attention ? "exclamationmark.circle" : "exclamationmark.triangle") }
    }

    struct Signal: Identifiable {
        var id: String
        var title: String
        var detail: String
        var level: Level
        var section: DeckSection
    }

    let model: AppModel
    /// Computed once per summary: the headline, level and Overview all read it, and it was
    /// rebuilt (with its localized strings) for each of them on every sample.
    let signals: [Signal]

    init(model: AppModel) {
        self.model = model
        self.signals = Self.signals(model)
    }

    private static func signals(_ model: AppModel) -> [Signal] {
        var result: [Signal] = []
        let live = model.live
        let formatter = UnitFormatter(units: model.settings.units)
        if let cpu = live.cpu, cpu.total > 0.85 {
            result.append(Signal(id: "cpu", title: String(localized: "Processors are saturated"),
                                 detail: String(localized: "CPU is at \(formatter.percent(cpu.total)); load average \(cpu.loadAverage.first.map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "–")."),
                                 level: cpu.total > 0.95 ? .warning : .attention, section: .compute))
        }
        if let memory = live.memory, memory.pressure != .normal {
            result.append(Signal(id: "memory", title: String(localized: "Memory pressure is \(memory.pressure.displayName.lowercased())"),
                                 detail: String(localized: "macOS is compressing or swapping to keep apps running. Swap in use: \(formatter.memory(memory.swapUsed))."),
                                 level: memory.pressure == .critical ? .warning : .attention, section: .memory))
        }
        for volume in live.disks?.volumes ?? [] where volume.kind != .system && volume.kind != .network && volume.total > 1_000_000_000 {
            if volume.freeFraction < 0.1 {
                result.append(Signal(id: "disk.\(volume.id)", title: String(localized: "\(volume.name) is nearly full"),
                                     detail: String(localized: "\(formatter.bytes(volume.free)) free of \(formatter.bytes(volume.total))."),
                                     level: volume.freeFraction < 0.05 ? .warning : .attention, section: .disks))
            }
        }
        for disk in live.diskHealth?.disks ?? [] where disk.status != .good {
            result.append(Signal(id: "health.\(disk.bsdName)", title: String(localized: "Drive health: \(disk.status.displayName)"),
                                 detail: DiskHealthMath.criticalWarningDescriptions(disk.criticalWarning).first ?? String(localized: "The drive reports wear or media errors."),
                                 level: disk.status == .failing ? .warning : .attention, section: .disks))
        }
        if let network = live.network, network.reachability == .offline {
            result.append(Signal(id: "net", title: String(localized: "No internet connection"),
                                 detail: String(localized: "macOS reports that no network path is available."), level: .warning, section: .network))
        }
        if let power = live.power {
            if power.thermalState == .serious || power.thermalState == .critical {
                result.append(Signal(id: "thermal", title: String(localized: "macOS is limiting performance to cool down"),
                                     detail: String(localized: "Thermal state: \(power.thermalState.displayName)."), level: power.thermalState == .critical ? .warning : .attention, section: .sensors))
            }
            if let battery = power.battery, battery.state == .discharging, battery.percentage < 0.15 {
                result.append(Signal(id: "battery", title: String(localized: "Battery is low"),
                                     detail: String(localized: "\(DeckFormat.percent(battery.percentage)) remaining\(battery.timeToEmpty.map { ", about \(DeckFormat.duration($0))" } ?? "")."),
                                     level: battery.percentage < 0.07 ? .warning : .attention, section: .power))
            }
        }
        for rule in model.settings.rules where model.ruleStatuses[rule.id]?.isActive == true {
            result.append(Signal(id: "rule.\(rule.id)", title: rule.name, detail: String(localized: "Rule is active: \(rule.metric.displayName) \(rule.comparison.displayName)."),
                                 level: .attention, section: .rules))
        }
        return result.sorted { $0.level > $1.level }
    }

    var level: Level { signals.map(\.level).max() ?? .calm }

    var headline: String {
        guard model.live.cpu != nil else { return String(localized: "Taking the first readings") }
        switch level {
        case .calm: return String(localized: "Everything is running comfortably")
        case .attention:
            return signals.count == 1 ? String(localized: "One thing is worth a look") : String(localized: "\(signals.count) things are worth a look")
        case .warning: return String(localized: "Needs attention")
        }
    }

    /// The resource closest to its limit, in plain language.
    var bottleneck: (title: String, detail: String, section: DeckSection)? {
        let live = model.live
        var candidates: [(score: Double, title: String, detail: String, section: DeckSection)] = []
        if let cpu = live.cpu {
            candidates.append((cpu.total, String(localized: "CPU"), String(localized: "\(DeckFormat.percent(cpu.total)) busy across \(cpu.logicalCoreCount) cores"), .compute))
        }
        if let gpu = live.gpu?.primary?.utilization.value {
            candidates.append((gpu, String(localized: "GPU"), String(localized: "\(DeckFormat.percent(gpu)) busy"), .compute))
        }
        if let memory = live.memory {
            candidates.append((memory.pressureLevel * 1.4, String(localized: "Memory"), String(localized: "Pressure \(memory.pressure.displayName.lowercased()), \(DeckFormat.percent(memory.usedFraction)) in use"), .memory))
        }
        if let root = live.disks?.volumes.first(where: \.isRootVolume) {
            candidates.append((max(0, (0.25 - root.freeFraction) * 4), String(localized: "Storage"), String(localized: "\(DeckFormat.bytes(root.free)) free on the startup disk"), .disks))
        }
        if let hot = live.sensors?.socHotspot.value {
            candidates.append((max(0, (hot - 60) / 40), String(localized: "Thermals"), String(localized: "Hottest SoC sensor at \(UnitFormatter(units: model.settings.units).temperature(hot))"), .sensors))
        }
        guard let top = candidates.max(by: { $0.score < $1.score }), top.score > 0.6 else { return nil }
        return (top.title, top.detail, top.section)
    }
}

/// Detects noteworthy transitions between successive samples.
@MainActor
final class ChangeFeed {
    struct Entry: Identifiable, Hashable {
        var id = UUID()
        var date: Date
        var symbol: String
        var text: String
        var section: DeckSection
    }

    private(set) var entries: [Entry] = []
    private var previousPrimary: String?? = nil
    private var previousReachability: Reachability?
    private var previousPressure: MemoryPressure?
    private var previousSource: PowerSourceKind?
    private var previousCharge: ChargeState?
    private var previousThermal: ThermalState?
    private var previousVolumes: Set<String>?
    private var previousVPN: Bool?

    func observe(_ live: LiveData, now: Date = Date()) -> Bool {
        let before = entries.count
        if let network = live.network {
            if let previous = previousPrimary, previous != network.primaryInterface {
                add(now, "arrow.triangle.swap", String(localized: "Primary network changed to \(network.primary?.displayName ?? String(localized: "none"))"), .network)
            }
            previousPrimary = .some(network.primaryInterface)
            if let previous = previousReachability, previous != network.reachability {
                add(now, network.reachability == .online ? "wifi" : "wifi.slash", String(localized: "Internet is now \(network.reachability.displayName.lowercased())"), .network)
            }
            previousReachability = network.reachability
            if let previous = previousVPN, previous != network.isVPNActive {
                add(now, "lock.shield", network.isVPNActive ? String(localized: "VPN connected") : String(localized: "VPN disconnected"), .network)
            }
            previousVPN = network.isVPNActive
        }
        if let memory = live.memory {
            if let previous = previousPressure, previous != memory.pressure {
                add(now, "memorychip", String(localized: "Memory pressure became \(memory.pressure.displayName.lowercased())"), .memory)
            }
            previousPressure = memory.pressure
        }
        if let power = live.power {
            if let previous = previousSource, previous != power.source {
                add(now, power.source == .battery ? "battery.75percent" : "powerplug", String(localized: "Now running on \(power.source.displayName.lowercased())"), .power)
            }
            previousSource = power.source
            if let previous = previousCharge, previous != power.chargeState, power.chargeState != .noBattery {
                add(now, "bolt", String(localized: "Battery: \(power.chargeState.displayName)"), .power)
            }
            previousCharge = power.chargeState
            if let previous = previousThermal, previous != power.thermalState {
                add(now, "thermometer.medium", String(localized: "Thermal state is \(power.thermalState.displayName.lowercased())"), .sensors)
            }
            previousThermal = power.thermalState
        }
        if let disks = live.disks {
            let current = Set(disks.volumes.filter { $0.kind != .system }.map(\.name))
            if let previous = previousVolumes {
                for name in current.subtracting(previous) { add(now, "externaldrive.badge.plus", String(localized: "\(name) mounted"), .disks) }
                for name in previous.subtracting(current) { add(now, "externaldrive.badge.minus", String(localized: "\(name) ejected"), .disks) }
            }
            previousVolumes = current
        }
        return entries.count != before
    }

    private func add(_ date: Date, _ symbol: String, _ text: String, _ section: DeckSection) {
        entries.insert(Entry(date: date, symbol: symbol, text: text, section: section), at: 0)
        if entries.count > 20 { entries.removeLast(entries.count - 20) }
    }
}
