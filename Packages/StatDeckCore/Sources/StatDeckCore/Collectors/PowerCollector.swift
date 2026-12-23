import Foundation
import IOKit
import IOKit.ps

/// Battery, adapter and UPS state from IOPowerSources and the AppleSmartBattery registry
/// entry, energy mode from ProcessInfo and power-management preferences, and system power
/// from documented SMC keys.
public actor PowerCollector: MetricCollector {
    public nonisolated let domain: MetricDomain = .power
    private var smc: SMCReader?
    private var smcAttempted = false
    private var highPowerCache: (source: PowerSourceKind, value: Bool?, time: Double)?
    /// The AppleSmartBattery registry entry, looked up once (again after wake).
    private var batteryService: io_service_t = IO_OBJECT_NULL
    private var batteryLookedUp = false

    public init() {}

    deinit {
        if batteryService != IO_OBJECT_NULL { IOObjectRelease(batteryService) }
    }

    public func resetBaseline() {
        if batteryService != IO_OBJECT_NULL { IOObjectRelease(batteryService) }
        batteryService = IO_OBJECT_NULL
        batteryLookedUp = false
    }

    public func collect(at instant: SampleInstant) async -> DomainSample? {
        let sources = Self.readPowerSources()
        let registry = readSmartBattery()
        let battery = sources.battery.map { PowerMath.battery(from: $0, registry: registry) }
        let adapter = registry.flatMap { PowerMath.adapter(from: $0) }
        let providing = IOPSGetProvidingPowerSourceType(nil)?.takeRetainedValue() as String?
        let source: PowerSourceKind = switch providing {
        case kIOPMACPowerKey: .ac
        case kIOPMBatteryPowerKey: .battery
        case kIOPMUPSPowerKey: .ups
        default: battery == nil ? .ac : .unknown
        }

        if !smcAttempted { smcAttempted = true; smc = SMCReader() }
        let systemPower = smc?.read("PSTR").flatMap { SensorKind.power.saneRange.contains($0) ? Measured($0) : nil }
            ?? .unsupported(String(localized: "This Mac does not publish total system power."))
        let adapterPower: Measured<Double>
        if source == .ac, let value = smc?.read("PDTR"), SensorKind.power.saneRange.contains(value) {
            adapterPower = Measured(value)
        } else {
            adapterPower = source == .ac
                ? .unsupported(String(localized: "Adapter input power is not published on this Mac."))
                : .unavailable(String(localized: "Not connected to a power adapter."))
        }

        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let thermal: ThermalState = switch ProcessInfo.processInfo.thermalState {
        case .nominal: .nominal
        case .fair: .fair
        case .serious: .serious
        case .critical: .critical
        @unknown default: .nominal
        }

        return .power(PowerSnapshot(
            source: source, battery: battery, adapter: source == .ac ? adapter : nil, ups: sources.ups,
            energyMode: PowerMath.energyMode(lowPowerEnabled: lowPower, highPowerPreference: cachedHighPower(source, at: instant.monotonic)),
            isLowPowerModeEnabled: lowPower, thermalState: thermal,
            systemPowerWatts: systemPower, adapterInputWatts: adapterPower))
    }

    private func cachedHighPower(_ source: PowerSourceKind, at t: Double) -> Bool? {
        if let cache = highPowerCache, cache.source == source, t - cache.time < 60 { return cache.value }
        let value = Self.highPowerPreference(for: source)
        highPowerCache = (source, value, t)
        return value
    }

    struct Sources { var battery: [String: Any]?; var ups: [UPSInfo] }

    static func readPowerSources() -> Sources {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else {
            return Sources(battery: nil, ups: [])
        }
        var battery: [String: Any]?
        var ups: [UPSInfo] = []
        for item in list {
            guard let description = IOPSGetPowerSourceDescription(blob, item)?.takeUnretainedValue() as? [String: Any] else { continue }
            let type = description[kIOPSTypeKey] as? String
            if type == kIOPSInternalBatteryType {
                battery = description
            } else if type == kIOPSUPSType {
                let current = description.double(kIOPSCurrentCapacityKey)
                let max = description.double(kIOPSMaxCapacityKey)
                let tte = description.double(kIOPSTimeToEmptyKey)
                ups.append(UPSInfo(name: description.string(kIOPSNameKey) ?? String(localized: "UPS"),
                                   percentage: (current != nil && max != nil && max! > 0) ? current! / max! : nil,
                                   isCharging: description.bool(kIOPSIsChargingKey),
                                   timeToEmpty: (tte ?? -1) > 0 ? tte! * 60 : nil,
                                   sourceState: description.string(kIOPSPowerSourceStateKey)))
            }
        }
        return Sources(battery: battery, ups: ups)
    }

    /// Registry keys the battery and adapter readings use. Fetching just these, rather than
    /// the entry's whole property dictionary (large nested battery and charger telemetry),
    /// keeps the 5-second power sample cheap.
    static let smartBatteryKeys = ["DesignCapacity", "AppleRawMaxCapacity", "AppleRawCurrentCapacity", "Voltage", "Amperage",
                                   "Temperature", "CycleCount", "ExternalConnected", "AdapterDetails", "ChargerData"]

    private func readSmartBattery() -> [String: Any]? {
        if !batteryLookedUp {
            batteryLookedUp = true
            batteryService = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        }
        guard batteryService != IO_OBJECT_NULL else { return nil }
        var result: [String: Any] = [:]
        for key in Self.smartBatteryKeys {
            if let value = IORegistry.property(key, of: batteryService) { result[key] = value }
        }
        guard !result.isEmpty else {
            // The entry went away; look it up again next time.
            resetBaseline()
            return nil
        }
        // Older batteries publish capacities only inside BatteryData.
        if result["DesignCapacity"] == nil || result["AppleRawMaxCapacity"] == nil || result["AppleRawCurrentCapacity"] == nil,
           let data = IORegistry.property("BatteryData", of: batteryService) {
            result["BatteryData"] = data
        }
        return result
    }

    /// Reads the per-source "HighPowerMode" preference. The file is world-readable and only
    /// read; StatDeck never changes energy mode.
    static func highPowerPreference(for source: PowerSourceKind) -> Bool? {
        let url = URL(fileURLWithPath: "/Library/Preferences/com.apple.PowerManagement.plist")
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        let key = source == .battery ? "Battery Power" : "AC Power"
        guard let settings = plist[key] as? [String: Any], let value = settings["HighPowerMode"] as? NSNumber else { return nil }
        return value.intValue == 1
    }
}

/// Pure conversions from IOKit dictionaries, separated for testing.
public enum PowerMath {
    public static func battery(from ps: [String: Any], registry: [String: Any]?) -> BatteryInfo {
        let current = ps.double(kIOPSCurrentCapacityKey) ?? 0
        let max = ps.double(kIOPSMaxCapacityKey) ?? 100
        let percentage = max > 0 ? Swift.min(1, Swift.max(0, current / max)) : 0
        let isCharging = ps.bool(kIOPSIsChargingKey) ?? false
        let isCharged = ps.bool(kIOPSIsChargedKey) ?? false
        let onAC = (ps.string(kIOPSPowerSourceStateKey) ?? "") == kIOPSACPowerValue
        let registryData = registry?.dict("BatteryData")
        let notChargingReason = (registry?.dict("ChargerData")?.int("NotChargingReason")) ?? 0

        let state: ChargeState
        if isCharging { state = .charging }
        else if onAC && (isCharged || percentage >= 0.995) { state = .charged }
        else if onAC { state = .notCharging }
        else { state = .discharging }

        let tte = ps.double(kIOPSTimeToEmptyKey)
        let ttf = ps.double(kIOPSTimeToFullChargeKey)
        let design = registry?.double("DesignCapacity") ?? registryData?.double("DesignCapacity")
        let full = registry?.double("AppleRawMaxCapacity") ?? registryData?.double("FullChargeCapacity")
        let remaining = registry?.double("AppleRawCurrentCapacity") ?? registryData?.double("RemainingCapacity")
        let voltage = registry?.double("Voltage").map { $0 / 1000 }
        let amperage = registry?.double("Amperage").map { signedMilliamps($0) / 1000 }
        let temperature = registry?.double("Temperature").map { $0 / 100 }
            .flatMap { SensorKind.temperature.saneRange.contains($0) ? $0 : nil }

        let condition = ps.string("BatteryHealthCondition") ?? ps.string("BatteryHealth")
        return BatteryInfo(
            percentage: percentage, state: state,
            timeToEmpty: state == .discharging && (tte ?? -1) > 0 ? tte! * 60 : nil,
            timeToFull: state == .charging && (ttf ?? -1) > 0 ? ttf! * 60 : nil,
            cycleCount: registry?.int("CycleCount"),
            designCapacitymAh: design, fullChargeCapacitymAh: full, currentCapacitymAh: remaining,
            condition: condition.map(localizedCondition), voltage: voltage, amperage: amperage,
            temperatureCelsius: temperature,
            isOptimizedChargingEngaged: state == .notCharging ? true : nil,
            notChargingReason: state == .notCharging && notChargingReason != 0
                ? String(localized: "macOS is holding the charge level (Optimized Charging or a charge limit).") : nil)
    }

    /// The registry stores signed milliamps in an unsigned 64-bit number.
    static func signedMilliamps(_ raw: Double) -> Double {
        raw > Double(Int64.max) ? raw - 18_446_744_073_709_551_616 : raw
    }

    static func localizedCondition(_ raw: String) -> String {
        switch raw {
        case "Good": String(localized: "Normal")
        case "Fair", "Check Battery", "Poor": String(localized: "Service recommended")
        case "Permanent Battery Failure": String(localized: "Service required")
        default: raw
        }
    }

    public static func adapter(from registry: [String: Any]) -> AdapterInfo? {
        guard registry.bool("ExternalConnected") == true, let details = registry.dict("AdapterDetails") else { return nil }
        let watts = details.double("Watts").flatMap { $0 > 0 ? $0 : nil }
        return AdapterInfo(name: details.string("Name") ?? details.string("Description"),
                           watts: watts, voltage: details.double("AdapterVoltage").map { $0 / 1000 },
                           current: details.double("Current").map { $0 / 1000 },
                           isWireless: details.bool("IsWireless"))
    }

    public static func energyMode(lowPowerEnabled: Bool, highPowerPreference: Bool?) -> EnergyMode {
        if lowPowerEnabled { return .lowPower }
        if highPowerPreference == true { return .highPower }
        return .automatic
    }
}
