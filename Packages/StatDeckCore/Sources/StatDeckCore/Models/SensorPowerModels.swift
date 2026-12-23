import Foundation

// MARK: - Sensors

public enum SensorKind: String, Sendable, Hashable, Codable, CaseIterable {
    case temperature, fan, voltage, current, power, frequency

    public var displayName: String {
        switch self {
        case .temperature: String(localized: "Temperatures")
        case .fan: String(localized: "Fans")
        case .voltage: String(localized: "Voltages")
        case .current: String(localized: "Currents")
        case .power: String(localized: "Power")
        case .frequency: String(localized: "Frequencies")
        }
    }

    /// Plausible physical range. Readings outside it are discarded, never clamped.
    public var saneRange: ClosedRange<Double> {
        switch self {
        case .temperature: -40...150
        case .fan: 0...12_000
        case .voltage: 0...60
        case .current: -30...30
        case .power: 0...500
        case .frequency: 1...10_000
        }
    }
}

public enum SensorGroup: String, Sendable, Hashable, Codable, CaseIterable {
    case cpu, gpu, soc, memory, storage, battery, power, airflow, enclosure, other

    public var displayName: String {
        switch self {
        case .cpu: String(localized: "CPU")
        case .gpu: String(localized: "GPU")
        case .soc: String(localized: "SoC")
        case .memory: String(localized: "Memory")
        case .storage: String(localized: "Storage")
        case .battery: String(localized: "Battery")
        case .power: String(localized: "Power delivery")
        case .airflow: String(localized: "Airflow")
        case .enclosure: String(localized: "Enclosure")
        case .other: String(localized: "Other")
        }
    }
}

public enum SensorSource: String, Sendable, Hashable, Codable {
    case hidEventSystem, smc, ioReport, nvme, smartBattery, derived

    public var displayName: String {
        switch self {
        case .hidEventSystem: String(localized: "HID sensor hub")
        case .smc: String(localized: "System Management Controller")
        case .ioReport: String(localized: "IOReport energy model")
        case .nvme: String(localized: "NVMe health log")
        case .smartBattery: String(localized: "Battery controller")
        case .derived: String(localized: "Derived by StatDeck")
        }
    }
}

public struct SensorReading: Sendable, Hashable, Identifiable {
    public var id: String          // stable: "<source>:<raw key>[:instance]"
    public var name: String        // as published by macOS, or a validated label
    public var rawKey: String      // provider key, for Detailed mode
    public var kind: SensorKind
    public var group: SensorGroup
    public var source: SensorSource
    public var value: Double
    public var isLabelValidated: Bool   // false for raw keys without a documented meaning
    public var note: String?

    public init(id: String, name: String, rawKey: String, kind: SensorKind, group: SensorGroup, source: SensorSource,
                value: Double, isLabelValidated: Bool, note: String? = nil) {
        self.id = id; self.name = name; self.rawKey = rawKey; self.kind = kind; self.group = group
        self.source = source; self.value = value; self.isLabelValidated = isLabelValidated; self.note = note
    }
}

public struct FanReading: Sendable, Hashable, Identifiable {
    public var id: Int
    public var name: String
    public var rpm: Double
    public var minimumRPM: Double?
    public var maximumRPM: Double?
    public var targetRPM: Double?
    public var isSystemControlled: Bool
    public var fraction: Double? {
        guard let minimumRPM, let maximumRPM, maximumRPM > minimumRPM else { return nil }
        return min(1, max(0, (rpm - minimumRPM) / (maximumRPM - minimumRPM)))
    }
    public init(id: Int, name: String, rpm: Double, minimumRPM: Double?, maximumRPM: Double?, targetRPM: Double?,
                isSystemControlled: Bool) {
        self.id = id; self.name = name; self.rpm = rpm; self.minimumRPM = minimumRPM; self.maximumRPM = maximumRPM
        self.targetRPM = targetRPM; self.isSystemControlled = isSystemControlled
    }
}

public struct SensorProviderStatus: Sendable, Hashable, Identifiable {
    public var id: String { source.rawValue }
    public var source: SensorSource
    public var availability: Availability
    public var readingCount: Int
    public init(source: SensorSource, availability: Availability, readingCount: Int) {
        self.source = source; self.availability = availability; self.readingCount = readingCount
    }
}

public struct SensorSnapshot: Sendable, Hashable {
    public var readings: [SensorReading]
    public var fans: [FanReading]
    public var providers: [SensorProviderStatus]
    /// Hottest SoC die sensor; the closest validated stand-in for "CPU temperature".
    public var socHotspot: Measured<Double>
    public var cpuPowerWatts: Measured<Double>
    public var gpuPowerWatts: Measured<Double>
    public var anePowerWatts: Measured<Double>
    public var dramPowerWatts: Measured<Double>
    public var systemPowerWatts: Measured<Double>
    public var cpuClusterFrequencies: [String: Double]  // cluster channel prefix → MHz
    public var gpuFrequencyMHz: Measured<Double>

    public init(readings: [SensorReading], fans: [FanReading], providers: [SensorProviderStatus],
                socHotspot: Measured<Double>, cpuPowerWatts: Measured<Double>, gpuPowerWatts: Measured<Double>,
                anePowerWatts: Measured<Double>, dramPowerWatts: Measured<Double>, systemPowerWatts: Measured<Double>,
                cpuClusterFrequencies: [String: Double], gpuFrequencyMHz: Measured<Double>) {
        self.readings = readings; self.fans = fans; self.providers = providers; self.socHotspot = socHotspot
        self.cpuPowerWatts = cpuPowerWatts; self.gpuPowerWatts = gpuPowerWatts; self.anePowerWatts = anePowerWatts
        self.dramPowerWatts = dramPowerWatts; self.systemPowerWatts = systemPowerWatts
        self.cpuClusterFrequencies = cpuClusterFrequencies; self.gpuFrequencyMHz = gpuFrequencyMHz
    }
}

// MARK: - Power

public enum ChargeState: String, Sendable, Hashable, Codable, CaseIterable {
    case charging, discharging, charged, notCharging, noBattery

    public var displayName: String {
        switch self {
        case .charging: String(localized: "Charging")
        case .discharging: String(localized: "On battery")
        case .charged: String(localized: "Charged")
        case .notCharging: String(localized: "Not charging")
        case .noBattery: String(localized: "No battery")
        }
    }
}

public enum PowerSourceKind: String, Sendable, Hashable, Codable {
    case ac, battery, ups, unknown

    public var displayName: String {
        switch self {
        case .ac: String(localized: "Power adapter")
        case .battery: String(localized: "Battery")
        case .ups: String(localized: "UPS")
        case .unknown: String(localized: "Unknown")
        }
    }
}

public struct BatteryInfo: Sendable, Hashable {
    public var percentage: Double                    // 0...1 as shown by macOS
    public var state: ChargeState
    public var timeToEmpty: TimeInterval?
    public var timeToFull: TimeInterval?
    public var cycleCount: Int?
    public var designCapacitymAh: Double?
    public var fullChargeCapacitymAh: Double?
    public var currentCapacitymAh: Double?
    public var healthFraction: Double? {
        guard let design = designCapacitymAh, let full = fullChargeCapacitymAh, design > 0 else { return nil }
        return full / design
    }
    public var condition: String?                   // "Normal", "Service Recommended"...
    public var voltage: Double?                     // volts
    public var amperage: Double?                    // amps, negative while discharging
    public var watts: Double? {
        guard let voltage, let amperage else { return nil }
        return voltage * amperage
    }
    public var temperatureCelsius: Double?
    public var isOptimizedChargingEngaged: Bool?
    public var notChargingReason: String?

    public init(percentage: Double, state: ChargeState, timeToEmpty: TimeInterval?, timeToFull: TimeInterval?,
                cycleCount: Int?, designCapacitymAh: Double?, fullChargeCapacitymAh: Double?,
                currentCapacitymAh: Double?, condition: String?, voltage: Double?, amperage: Double?,
                temperatureCelsius: Double?, isOptimizedChargingEngaged: Bool?, notChargingReason: String?) {
        self.percentage = percentage; self.state = state; self.timeToEmpty = timeToEmpty; self.timeToFull = timeToFull
        self.cycleCount = cycleCount; self.designCapacitymAh = designCapacitymAh
        self.fullChargeCapacitymAh = fullChargeCapacitymAh; self.currentCapacitymAh = currentCapacitymAh
        self.condition = condition; self.voltage = voltage; self.amperage = amperage
        self.temperatureCelsius = temperatureCelsius; self.isOptimizedChargingEngaged = isOptimizedChargingEngaged
        self.notChargingReason = notChargingReason
    }
}

public struct AdapterInfo: Sendable, Hashable {
    public var name: String?
    public var watts: Double?
    public var voltage: Double?
    public var current: Double?
    public var isWireless: Bool?
    public init(name: String?, watts: Double?, voltage: Double?, current: Double?, isWireless: Bool?) {
        self.name = name; self.watts = watts; self.voltage = voltage; self.current = current; self.isWireless = isWireless
    }
}

public struct UPSInfo: Sendable, Hashable, Identifiable {
    public var id: String { name }
    public var name: String
    public var percentage: Double?
    public var isCharging: Bool?
    public var timeToEmpty: TimeInterval?
    public var sourceState: String?
    public init(name: String, percentage: Double?, isCharging: Bool?, timeToEmpty: TimeInterval?, sourceState: String?) {
        self.name = name; self.percentage = percentage; self.isCharging = isCharging; self.timeToEmpty = timeToEmpty
        self.sourceState = sourceState
    }
}

public enum EnergyMode: String, Sendable, Hashable, Codable {
    case automatic, lowPower, highPower, unknown

    public var displayName: String {
        switch self {
        case .automatic: String(localized: "Automatic")
        case .lowPower: String(localized: "Low Power")
        case .highPower: String(localized: "High Power")
        case .unknown: String(localized: "Unknown")
        }
    }
}

public enum ThermalState: String, Sendable, Hashable, Codable {
    case nominal, fair, serious, critical

    public var displayName: String {
        switch self {
        case .nominal: String(localized: "Nominal")
        case .fair: String(localized: "Fair")
        case .serious: String(localized: "Serious")
        case .critical: String(localized: "Critical")
        }
    }
}

public struct PowerSnapshot: Sendable, Hashable {
    public var source: PowerSourceKind
    public var battery: BatteryInfo?
    public var adapter: AdapterInfo?
    public var ups: [UPSInfo]
    public var energyMode: EnergyMode
    public var isLowPowerModeEnabled: Bool
    public var thermalState: ThermalState
    /// Total system power reported by the SMC ("PSTR"), when the model exposes it.
    public var systemPowerWatts: Measured<Double>
    /// DC input power from the adapter ("PDTR"), when exposed.
    public var adapterInputWatts: Measured<Double>

    public init(source: PowerSourceKind, battery: BatteryInfo?, adapter: AdapterInfo?, ups: [UPSInfo],
                energyMode: EnergyMode, isLowPowerModeEnabled: Bool, thermalState: ThermalState,
                systemPowerWatts: Measured<Double>, adapterInputWatts: Measured<Double>) {
        self.source = source; self.battery = battery; self.adapter = adapter; self.ups = ups
        self.energyMode = energyMode; self.isLowPowerModeEnabled = isLowPowerModeEnabled
        self.thermalState = thermalState; self.systemPowerWatts = systemPowerWatts
        self.adapterInputWatts = adapterInputWatts
    }

    public var chargeState: ChargeState { battery?.state ?? .noBattery }
}

public struct AccessoryBattery: Sendable, Hashable, Identifiable {
    public enum Component: String, Sendable, Hashable, Codable {
        case single, left, right, caseUnit

        public var displayName: String {
            switch self {
            case .single: String(localized: "Battery")
            case .left: String(localized: "Left")
            case .right: String(localized: "Right")
            case .caseUnit: String(localized: "Case")
            }
        }
    }
    public var id: String
    public var name: String
    public var category: String      // "Keyboard", "Mouse", "Trackpad", "Headphones", "Other"
    public var levels: [Component: Double]
    public var isCharging: Bool?
    public var source: String        // provenance, for honesty in the UI

    public init(id: String, name: String, category: String, levels: [Component: Double], isCharging: Bool?, source: String) {
        self.id = id; self.name = name; self.category = category; self.levels = levels; self.isCharging = isCharging
        self.source = source
    }

    public var lowestLevel: Double? { levels.values.min() }
}

public struct AccessorySnapshot: Sendable, Hashable {
    public var accessories: [AccessoryBattery]
    public var note: Availability
    public init(accessories: [AccessoryBattery], note: Availability) {
        self.accessories = accessories; self.note = note
    }
}
