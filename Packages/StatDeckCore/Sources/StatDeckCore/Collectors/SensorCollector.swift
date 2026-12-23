import Foundation
import CStatDeckNative

/// Documented meaning of an SMC key. Only keys in this table get a human-readable name;
/// every other key is shown by its raw code in Detailed mode.
public struct SMCKeyDefinition: Sendable, Hashable {
    public var key: String
    public var name: String
    public var kind: SensorKind
    public var group: SensorGroup
    /// Model identifier prefixes where the meaning has been verified. Empty = all Apple silicon.
    public var verifiedModels: [String]
    public var provenance: String
}

/// Compatibility table: which providers and keys are trusted on which Macs.
public enum SensorCompatibility {
    public static let smcKeys: [SMCKeyDefinition] = [
        SMCKeyDefinition(key: "PSTR", name: String(localized: "System total power"), kind: .power, group: .power,
                         verifiedModels: [], provenance: "SMC key used by macOS power tooling; verified on Mac17,8"),
        SMCKeyDefinition(key: "PDTR", name: String(localized: "Power adapter input"), kind: .power, group: .power,
                         verifiedModels: [], provenance: "SMC DC-in power; verified on Mac17,8"),
        SMCKeyDefinition(key: "TB0T", name: String(localized: "Battery sensor 1"), kind: .temperature, group: .battery,
                         verifiedModels: [], provenance: "Battery pack thermistor; matches gas-gauge reading"),
        SMCKeyDefinition(key: "TB1T", name: String(localized: "Battery sensor 2"), kind: .temperature, group: .battery,
                         verifiedModels: [], provenance: "Battery pack thermistor"),
        SMCKeyDefinition(key: "TB2T", name: String(localized: "Battery sensor 3"), kind: .temperature, group: .battery,
                         verifiedModels: [], provenance: "Battery pack thermistor"),
        SMCKeyDefinition(key: "VD0R", name: String(localized: "DC input voltage"), kind: .voltage, group: .power,
                         verifiedModels: [], provenance: "SMC DC-in rail"),
        SMCKeyDefinition(key: "ID0R", name: String(localized: "DC input current"), kind: .current, group: .power,
                         verifiedModels: [], provenance: "SMC DC-in rail"),
    ]

    /// Models where the full provider set has been exercised and values cross-checked.
    public static let verifiedModels: [String: String] = [
        "Mac17,8": "MacBook Pro (M5 Pro): HID die/battery/NAND temperatures, 2 SMC fans, PSTR/PDTR power, IOReport GPU energy and DVFS residency verified. IOReport CPU energy reports zero.",
    ]

    /// Group for a sensor name published by the HID sensor hub.
    public static func group(forHIDName name: String) -> SensorGroup {
        let lower = name.lowercased()
        if lower.hasPrefix("pmu tdie") || lower.hasPrefix("pmu tcal") || lower.hasPrefix("pmu tdev") || lower.hasPrefix("soc") { return .soc }
        if lower.contains("gas gauge") || lower.contains("battery") { return .battery }
        if lower.contains("nand") || lower.contains("ssd") { return .storage }
        if lower.contains("gpu") { return .gpu }
        if lower.contains("cpu") || lower.contains("pacc") || lower.contains("eacc") { return .cpu }
        if lower.contains("als") || lower.contains("ambient") { return .enclosure }
        return .other
    }

    /// Plausible range for temperatures reported inside a running Mac. Sentinels such as
    /// -1 or large negative numbers mean "no reading" and are discarded.
    public static let internalTemperatureRange: ClosedRange<Double> = 0.5...130
}

/// Temperatures, voltages and currents from the HID sensor hub, fans and documented power
/// keys from the SMC, and modelled power/frequency from IOReport. Each provider fails
/// independently; a failure is reported in `providers` and never stalls other collectors.
public actor SensorCollector: MetricCollector {
    public nonisolated let domain: MetricDomain = .sensors
    private let telemetry: PowerTelemetry?
    private let topology: CPUTopology
    private var hid: NativeHandle?
    private var hidAttempted = false
    private var smc: SMCReader?
    private var smcAttempted = false
    private var includeRawSMC = false
    private var rawSMCKeys: [UInt32]?
    private var fanCount: Int?
    private var fanLimits: [Int: (minimum: Double?, maximum: Double?)] = [:]

    public init(telemetry: PowerTelemetry?, topology: CPUTopology) {
        self.telemetry = telemetry
        self.topology = topology
    }

    public func resetBaseline() {
        // Re-open the HID client after wake: services can be re-registered.
        hid = nil
        hidAttempted = false
        hidCatalogs.removeAll()
    }

    /// Every HID sensor is read only while a full sensor list is on screen. Otherwise only
    /// what history, rules and the menu bar need: SoC die and battery temperatures, plus
    /// sensors the user marked as favourites or referenced in a rule.
    public func setIncludeAllSensors(_ include: Bool) { includeAllSensors = include }
    public func setTrackedSensors(_ ids: Set<String>) { trackedSensorIDs = ids }
    private var includeAllSensors = false
    private var trackedSensorIDs: Set<String> = []

    /// Names, IDs and groups per HID service, described once per client: a name lookup is
    /// an IPC round trip per sensor and never changes while the client is open.
    private struct HIDSensor {
        var index: Int32
        var id: String
        var name: String
        var display: String
        var group: SensorGroup
        var isBackground: Bool
    }
    private var hidCatalogs: [UInt32: [HIDSensor]] = [:]

    /// Unidentified SMC keys are only read while Detailed mode's raw section is visible.
    public func setIncludeRawSMC(_ include: Bool) { includeRawSMC = include }
    public func setIncludeElectrical(_ include: Bool) { includeElectrical = include }
    private var includeElectrical = false

    public func collect(at instant: SampleInstant) async -> DomainSample? {
        var readings: [SensorReading] = []
        var providers: [SensorProviderStatus] = []

        // HID sensor hub.
        if !hidAttempted {
            hidAttempted = true
            hid = NativeHandle(sd_hid_open()) { sd_hid_close($0) }
        }
        if let hid {
            let before = readings.count
            readings += readHID(hid, kind: SDHIDSensorKindTemperature, as: .temperature, all: includeAllSensors)
            // Voltage and current rails are ~140 IPC round trips; read them only when a
            // detailed sensor list is on screen.
            if includeElectrical {
                readings += readHID(hid, kind: SDHIDSensorKindVoltage, as: .voltage, all: true)
                readings += readHID(hid, kind: SDHIDSensorKindCurrent, as: .current, all: true)
            }
            providers.append(SensorProviderStatus(source: .hidEventSystem, availability: .available, readingCount: readings.count - before))
        } else {
            providers.append(SensorProviderStatus(source: .hidEventSystem,
                                                  availability: .unsupported(String(localized: "The HID sensor hub is not available on this Mac.")),
                                                  readingCount: 0))
        }

        // SMC.
        if !smcAttempted {
            smcAttempted = true
            smc = SMCReader()
        }
        var fans: [FanReading] = []
        var systemPower: Measured<Double> = .unsupported(String(localized: "This Mac does not publish total system power."))
        if let smc {
            let before = readings.count
            fans = readFans(smc)
            for definition in SensorCompatibility.smcKeys {
                guard let value = smc.read(definition.key) else { continue }
                let valid = definition.kind == .temperature
                    ? SensorCompatibility.internalTemperatureRange.contains(value)
                    : definition.kind.saneRange.contains(value)
                guard valid else { continue }
                readings.append(SensorReading(id: "smc:\(definition.key)", name: definition.name, rawKey: definition.key,
                                              kind: definition.kind, group: definition.group, source: .smc, value: value,
                                              isLabelValidated: true, note: definition.provenance))
                if definition.key == "PSTR" { systemPower = Measured(value) }
            }
            if includeRawSMC { readings += readRawSMC(smc) }
            providers.append(SensorProviderStatus(source: .smc, availability: .available, readingCount: readings.count - before + fans.count))
        } else {
            providers.append(SensorProviderStatus(source: .smc,
                                                  availability: .unsupported(String(localized: "The System Management Controller could not be opened.")),
                                                  readingCount: 0))
        }

        // IOReport energy model and DVFS residency.
        var cpuPower: Measured<Double> = .unsupported(String(localized: "Not available."))
        var gpuPower = cpuPower, anePower = cpuPower, dramPower = cpuPower
        var clusterFrequencies: [String: Double] = [:]
        var gpuFrequency: Measured<Double> = .unsupported(String(localized: "Not available."))
        if let reading = await telemetry?.reading() {
            cpuPower = reading.cpuWatts; gpuPower = reading.gpuWatts
            anePower = reading.aneWatts; dramPower = reading.dramWatts
            gpuFrequency = reading.gpuFrequencyMHz
            var count = 0
            for (label, measured) in [("CPU", cpuPower), ("GPU", gpuPower), ("Neural Engine", anePower), ("Memory", dramPower)] {
                guard let value = measured.value, SensorKind.power.saneRange.contains(value) else { continue }
                let group: SensorGroup = label == "GPU" ? .gpu : label == "Memory" ? .memory : label == "CPU" ? .cpu : .soc
                readings.append(SensorReading(id: "ioreport:power:\(label)", name: String(localized: "\(label) power"),
                                              rawKey: "Energy Model/\(label)", kind: .power, group: group, source: .ioReport,
                                              value: value, isLabelValidated: true, note: measured.availability.explanation))
                count += 1
            }
            for cluster in topology.clusters {
                guard let letter = topology.letterForCluster[cluster.id], let mhz = reading.clusterFrequencyMHz[letter],
                      SensorKind.frequency.saneRange.contains(mhz) else { continue }
                clusterFrequencies[cluster.name] = mhz
                readings.append(SensorReading(id: "ioreport:freq:\(letter)", name: String(localized: "\(cluster.name) cores"),
                                              rawKey: "CPU Core Performance States/\(letter)", kind: .frequency, group: .cpu,
                                              source: .ioReport, value: mhz, isLabelValidated: true,
                                              note: reading.clusterFrequencyNote.explanation))
                count += 1
            }
            if let mhz = gpuFrequency.value, SensorKind.frequency.saneRange.contains(mhz) {
                readings.append(SensorReading(id: "ioreport:freq:gpu", name: String(localized: "GPU"), rawKey: "GPU Performance States",
                                              kind: .frequency, group: .gpu, source: .ioReport, value: mhz,
                                              isLabelValidated: true, note: gpuFrequency.availability.explanation))
                count += 1
            }
            let usable = count > 0 || [cpuPower, gpuPower, anePower, dramPower].contains { $0.availability.isUsable }
            let pending = [cpuPower, gpuPower].contains { if case .unavailable = $0.availability { true } else { false } }
            providers.append(SensorProviderStatus(
                source: .ioReport,
                availability: usable ? .available : pending ? .unavailable(String(localized: "Waiting for the first energy sample."))
                    : .unsupported(String(localized: "The IOReport energy model is not available on this Mac.")),
                readingCount: count))
        }

        let dieTemps = readings.filter { $0.kind == .temperature && $0.source == .hidEventSystem && $0.rawKey.lowercased().hasPrefix("pmu tdie") }
        let hotspot: Measured<Double> = dieTemps.map(\.value).max().map { Measured($0) }
            ?? .unsupported(String(localized: "No SoC die temperature sensors are published on this Mac."))

        return .sensors(SensorSnapshot(readings: readings, fans: fans, providers: providers, socHotspot: hotspot,
                                       cpuPowerWatts: cpuPower, gpuPowerWatts: gpuPower, anePowerWatts: anePower,
                                       dramPowerWatts: dramPower, systemPowerWatts: systemPower,
                                       cpuClusterFrequencies: clusterFrequencies, gpuFrequencyMHz: gpuFrequency))
    }

    private func hidCatalog(_ handle: NativeHandle, kind: SDHIDSensorKind, as sensorKind: SensorKind) -> [HIDSensor] {
        if let cached = hidCatalogs[kind.rawValue] { return cached }
        var buffer = [SDHIDReading](repeating: SDHIDReading(), count: 256)
        let count = Int(sd_hid_describe(handle.pointer, kind, &buffer, Int32(buffer.count)))
        var entries: [(index: Int32, name: String, registryID: UInt64)] = []
        for i in 0..<max(0, count) {
            var reading = buffer[i]
            let name = withUnsafeBytes(of: &reading.name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            guard !name.isEmpty else { continue }   // never invent a name
            entries.append((Int32(i), name, reading.registryID))
        }
        // Several PMUs publish identically named sensors; number them in registry order.
        entries.sort { ($0.name, $0.registryID) < ($1.name, $1.registryID) }
        let totals = Dictionary(grouping: entries, by: \.name).mapValues(\.count)
        var instanceCounter: [String: Int] = [:]
        let catalog = entries.map { entry -> HIDSensor in
            instanceCounter[entry.name, default: 0] += 1
            let instance = instanceCounter[entry.name]!
            let group: SensorGroup = sensorKind == .temperature ? SensorCompatibility.group(forHIDName: entry.name) : .power
            return HIDSensor(index: entry.index, id: "hid:\(sensorKind.rawValue):\(entry.name):\(instance)", name: entry.name,
                             display: (totals[entry.name] ?? 1) > 1 ? "\(entry.name) · \(instance)" : entry.name,
                             group: group,
                             isBackground: entry.name.lowercased().hasPrefix("pmu tdie") || group == .battery)
        }
        hidCatalogs[kind.rawValue] = catalog
        return catalog
    }

    private func readHID(_ handle: NativeHandle, kind: SDHIDSensorKind, as sensorKind: SensorKind, all: Bool) -> [SensorReading] {
        let catalog = hidCatalog(handle, kind: kind, as: sensorKind)
        let chosen = all ? catalog : catalog.filter { $0.isBackground || trackedSensorIDs.contains($0.id) }
        guard !chosen.isEmpty else { return [] }
        let indices = chosen.map(\.index)
        var values = [Double](repeating: .nan, count: chosen.count)
        indices.withUnsafeBufferPointer { indexBuffer in
            values.withUnsafeMutableBufferPointer { valueBuffer in
                sd_hid_read_values(handle.pointer, kind, indexBuffer.baseAddress!, Int32(chosen.count), valueBuffer.baseAddress!)
            }
        }
        var result: [SensorReading] = []
        result.reserveCapacity(chosen.count)
        for (sensor, value) in zip(chosen, values) {
            let valid = sensorKind == .temperature
                ? SensorCompatibility.internalTemperatureRange.contains(value)
                : sensorKind.saneRange.contains(value) && value != 0
            guard valid, value.isFinite else { continue }
            result.append(SensorReading(id: sensor.id, name: sensor.display, rawKey: sensor.name, kind: sensorKind, group: sensor.group,
                                        source: .hidEventSystem, value: value, isLabelValidated: true))
        }
        return result
    }

    private func readFans(_ smc: SMCReader) -> [FanReading] {
        if fanCount == nil { fanCount = smc.read("FNum").map { Int($0) } ?? 0 }
        guard let fanCount, fanCount > 0, fanCount <= 8 else { return [] }
        var fans: [FanReading] = []
        for i in 0..<fanCount {
            guard let rpm = smc.read("F\(i)Ac"), SensorKind.fan.saneRange.contains(rpm) else { continue }
            // A fan's minimum and maximum speeds are fixed; read them once.
            if fanLimits[i] == nil {
                fanLimits[i] = (smc.read("F\(i)Mn").flatMap { SensorKind.fan.saneRange.contains($0) ? $0 : nil },
                                smc.read("F\(i)Mx").flatMap { SensorKind.fan.saneRange.contains($0) ? $0 : nil })
            }
            let (minimum, maximum) = fanLimits[i] ?? (nil, nil)
            let target = smc.read("F\(i)Tg").flatMap { SensorKind.fan.saneRange.contains($0) ? $0 : nil }
            let mode = smc.read("F\(i)md") ?? 0
            fans.append(FanReading(id: i, name: String(localized: "Fan \(i + 1)"),
                                   rpm: rpm, minimumRPM: minimum, maximumRPM: maximum, targetRPM: target,
                                   isSystemControlled: mode == 0))
        }
        return fans
    }

    private func readRawSMC(_ smc: SMCReader) -> [SensorReading] {
        if rawSMCKeys == nil {
            let known = Set(SensorCompatibility.smcKeys.map { SMCReader.fourCC($0.key) })
            rawSMCKeys = smc.allKeys().filter { code in
                guard !known.contains(code) else { return false }
                let first = UInt8((code >> 24) & 0xff)
                guard first == UInt8(ascii: "T") || first == UInt8(ascii: "P") else { return false }
                return smc.type(of: code) == "flt "
            }
        }
        var result: [SensorReading] = []
        for code in rawSMCKeys ?? [] {
            guard let value = smc.read(code: code) else { continue }
            let key = SMCReader.string(code)
            let kind: SensorKind = key.hasPrefix("T") ? .temperature : .power
            let valid = kind == .temperature ? SensorCompatibility.internalTemperatureRange.contains(value) : (0.001...500).contains(value)
            guard valid else { continue }
            result.append(SensorReading(id: "smc:\(key)", name: key, rawKey: key, kind: kind, group: .other, source: .smc,
                                        value: value, isLabelValidated: false,
                                        note: String(localized: "Unidentified SMC key. Its meaning is not documented for this Mac.")))
        }
        return result
    }
}
