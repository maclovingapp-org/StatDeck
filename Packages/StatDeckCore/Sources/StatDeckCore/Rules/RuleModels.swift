import Foundation

/// A measurement a rule can watch. Parameterised cases name the specific source.
public enum RuleMetric: Sendable, Hashable, Codable {
    case cpuUsage
    case loadAverage
    case gpuUsage
    case memoryPressure
    case memoryUsed
    case memoryFree
    case swapUsed
    case diskFreePercent(volumeID: String)
    case diskFreeBytes(volumeID: String)
    case diskHealth(bsdName: String)
    case diskTemperature(bsdName: String)
    case reachability
    case latency(target: String)
    case primaryInterface
    case wifiNetwork
    case vpnActive
    case localIPAddress
    case publicIPAddress
    case socTemperature
    case sensor(id: String)
    case fanSpeed(fanID: Int)
    case systemPower
    case batteryPercent
    case chargeState
    case powerSource
    case batteryHealth
    case batteryTimeRemaining
    case weatherTemperature(locationID: UUID)
    case weatherCondition(locationID: UUID)
    case severeWeatherAlert(locationID: UUID)
    case daylightSavingChange(timeZoneID: String)

    public enum Category: String, Sendable, CaseIterable {
        case compute, memory, storage, network, sensors, power, weather, time

        public var displayName: String {
            switch self {
            case .compute: String(localized: "CPU & GPU")
            case .memory: String(localized: "Memory")
            case .storage: String(localized: "Disks")
            case .network: String(localized: "Network")
            case .sensors: String(localized: "Sensors & Fans")
            case .power: String(localized: "Power")
            case .weather: String(localized: "Weather")
            case .time: String(localized: "Time")
            }
        }
    }

    public var category: Category {
        switch self {
        case .cpuUsage, .loadAverage, .gpuUsage: .compute
        case .memoryPressure, .memoryUsed, .memoryFree, .swapUsed: .memory
        case .diskFreePercent, .diskFreeBytes, .diskHealth, .diskTemperature: .storage
        case .reachability, .latency, .primaryInterface, .wifiNetwork, .vpnActive, .localIPAddress, .publicIPAddress: .network
        case .socTemperature, .sensor, .fanSpeed, .systemPower: .sensors
        case .batteryPercent, .chargeState, .powerSource, .batteryHealth, .batteryTimeRemaining: .power
        case .weatherTemperature, .weatherCondition, .severeWeatherAlert: .weather
        case .daylightSavingChange: .time
        }
    }

    /// Whether the metric produces numbers (threshold rules) or text states (change rules).
    public var isNumeric: Bool {
        switch self {
        case .memoryPressure, .diskHealth, .reachability, .primaryInterface, .wifiNetwork, .vpnActive, .localIPAddress,
             .publicIPAddress, .chargeState, .powerSource, .weatherCondition, .severeWeatherAlert:
            false
        default:
            true
        }
    }

    public var displayName: String {
        switch self {
        case .cpuUsage: String(localized: "CPU usage")
        case .loadAverage: String(localized: "Load average (1 min)")
        case .gpuUsage: String(localized: "GPU usage")
        case .memoryPressure: String(localized: "Memory pressure")
        case .memoryUsed: String(localized: "Memory used")
        case .memoryFree: String(localized: "Memory available")
        case .swapUsed: String(localized: "Swap used")
        case .diskFreePercent: String(localized: "Disk free space (%)")
        case .diskFreeBytes: String(localized: "Disk free space")
        case .diskHealth: String(localized: "Disk health")
        case .diskTemperature: String(localized: "Disk temperature")
        case .reachability: String(localized: "Internet connectivity")
        case .latency: String(localized: "Latency")
        case .primaryInterface: String(localized: "Primary interface")
        case .wifiNetwork: String(localized: "Wi-Fi network")
        case .vpnActive: String(localized: "VPN")
        case .localIPAddress: String(localized: "Local IP address")
        case .publicIPAddress: String(localized: "Public IP address")
        case .socTemperature: String(localized: "SoC temperature")
        case .sensor: String(localized: "Sensor reading")
        case .fanSpeed: String(localized: "Fan speed")
        case .systemPower: String(localized: "System power")
        case .batteryPercent: String(localized: "Battery level")
        case .chargeState: String(localized: "Charge state")
        case .powerSource: String(localized: "Power source")
        case .batteryHealth: String(localized: "Battery health")
        case .batteryTimeRemaining: String(localized: "Battery time remaining")
        case .weatherTemperature: String(localized: "Outside temperature")
        case .weatherCondition: String(localized: "Weather condition")
        case .severeWeatherAlert: String(localized: "Severe weather alert")
        case .daylightSavingChange: String(localized: "Days until clock change")
        }
    }

    /// Unit shown next to thresholds in the editor. Percent metrics are stored as 0...100.
    public var unitLabel: String {
        switch self {
        case .cpuUsage, .gpuUsage, .memoryUsed, .diskFreePercent, .batteryPercent, .batteryHealth: "%"
        case .memoryFree, .swapUsed, .diskFreeBytes: "GB"
        case .diskTemperature, .socTemperature, .weatherTemperature: "°C"
        case .latency: "ms"
        case .fanSpeed: "rpm"
        case .systemPower: "W"
        case .batteryTimeRemaining: String(localized: "min")
        case .daylightSavingChange: String(localized: "days")
        case .sensor: ""
        case .loadAverage: ""
        default: ""
        }
    }

    /// Text states a change rule can target, when the set is known.
    public var knownStates: [String] {
        switch self {
        case .memoryPressure: MemoryPressure.allCases.map(\.rawValue)
        case .diskHealth: ["good", "attention", "failing"]
        case .reachability: ["online", "offline", "constrained"]
        case .vpnActive: ["on", "off"]
        case .chargeState: ChargeState.allCases.map(\.rawValue)
        case .powerSource: ["ac", "battery", "ups"]
        case .severeWeatherAlert: ["none", "minor", "moderate", "severe", "extreme"]
        default: []
        }
    }

    /// Needs network or permission-backed data that may be off by default.
    public var requiredDomain: MetricDomain? {
        switch self {
        case .cpuUsage, .loadAverage: .cpu
        case .gpuUsage: .gpu
        case .memoryPressure, .memoryUsed, .memoryFree, .swapUsed: .memory
        case .diskFreePercent, .diskFreeBytes: .disks
        case .diskHealth, .diskTemperature: .diskHealth
        case .reachability, .primaryInterface, .vpnActive, .localIPAddress: .network
        case .latency: .latency
        case .wifiNetwork: .wifi
        case .publicIPAddress: .publicIP
        case .socTemperature, .sensor, .fanSpeed, .systemPower: .sensors
        case .batteryPercent, .chargeState, .powerSource, .batteryHealth, .batteryTimeRemaining: .power
        case .weatherTemperature, .weatherCondition, .severeWeatherAlert: .weather
        case .daylightSavingChange: nil
        }
    }
}

public enum RuleComparison: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case above, below, equals, changesTo, changesFrom, changes, becomesUnavailable

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .above: String(localized: "rises above")
        case .below: String(localized: "falls below")
        case .equals: String(localized: "equals")
        case .changesTo: String(localized: "changes to")
        case .changesFrom: String(localized: "changes from")
        case .changes: String(localized: "changes")
        case .becomesUnavailable: String(localized: "becomes unavailable")
        }
    }

    public var isThreshold: Bool { self == .above || self == .below || self == .equals }
    public var needsText: Bool { self == .changesTo || self == .changesFrom }

    public static func options(numeric: Bool) -> [RuleComparison] {
        numeric ? [.above, .below, .equals, .becomesUnavailable] : [.changesTo, .changesFrom, .changes, .becomesUnavailable]
    }
}

public struct RuleSchedule: Sendable, Hashable, Codable {
    /// Gregorian weekdays (1 = Sunday … 7 = Saturday). Empty means every day.
    public var weekdays: Set<Int>
    /// Minutes after local midnight. When both are set the rule only fires in that window;
    /// a window whose end is before its start wraps past midnight.
    public var startMinute: Int?
    public var endMinute: Int?

    public init(weekdays: Set<Int> = [], startMinute: Int? = nil, endMinute: Int? = nil) {
        self.weekdays = weekdays; self.startMinute = startMinute; self.endMinute = endMinute
    }

    public static let always = RuleSchedule()

    public func isActive(at date: Date, calendar: Calendar = .current) -> Bool {
        let parts = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        if !weekdays.isEmpty, let weekday = parts.weekday, !weekdays.contains(weekday) { return false }
        guard let start = startMinute, let end = endMinute, start != end else { return true }
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        return start < end ? (minute >= start && minute < end) : (minute >= start || minute < end)
    }
}

public enum PowerConstraint: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case any, onBattery, onPower
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .any: String(localized: "Any power source")
        case .onBattery: String(localized: "Only on battery")
        case .onPower: String(localized: "Only on power adapter")
        }
    }
}

public enum RuleSeverity: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case temporary, persistent
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .temporary: String(localized: "Banner (temporary)")
        case .persistent: String(localized: "Alert (stays until dismissed)")
        }
    }
}

public struct Rule: Sendable, Hashable, Codable, Identifiable {
    public var id: UUID
    public var name: String
    public var isEnabled: Bool
    public var metric: RuleMetric
    public var comparison: RuleComparison
    /// Threshold in the metric's editor unit (percent as 0...100, GB for sizes, °C…).
    public var threshold: Double
    public var targetText: String
    /// Condition must hold this long before firing.
    public var duration: TimeInterval
    /// Recovery requires crossing back past threshold ∓ hysteresis.
    public var hysteresis: Double
    /// Minimum time between notifications from this rule.
    public var cooldown: TimeInterval
    public var schedule: RuleSchedule
    public var powerConstraint: PowerConstraint
    public var severity: RuleSeverity
    public var soundName: String?          // nil = silent, "default" = system default
    public var notifyOnRecovery: Bool
    public var createdAt: Date

    public init(id: UUID = UUID(), name: String, isEnabled: Bool = true, metric: RuleMetric, comparison: RuleComparison,
                threshold: Double = 0, targetText: String = "", duration: TimeInterval = 0, hysteresis: Double = 0,
                cooldown: TimeInterval = 600, schedule: RuleSchedule = .always, powerConstraint: PowerConstraint = .any,
                severity: RuleSeverity = .temporary, soundName: String? = "default", notifyOnRecovery: Bool = false,
                createdAt: Date = Date()) {
        self.id = id; self.name = name; self.isEnabled = isEnabled; self.metric = metric; self.comparison = comparison
        self.threshold = threshold; self.targetText = targetText; self.duration = max(0, duration)
        self.hysteresis = max(0, hysteresis); self.cooldown = max(0, cooldown); self.schedule = schedule
        self.powerConstraint = powerConstraint; self.severity = severity; self.soundName = soundName
        self.notifyOnRecovery = notifyOnRecovery; self.createdAt = createdAt
    }

    /// Validation used by the editor and by settings import.
    public var validationErrors: [String] {
        var errors: [String] = []
        if name.trimmingCharacters(in: .whitespaces).isEmpty { errors.append(String(localized: "Give the rule a name.")) }
        if comparison.isThreshold && !metric.isNumeric { errors.append(String(localized: "This measurement has states, not numbers.")) }
        if comparison.needsText && targetText.isEmpty { errors.append(String(localized: "Choose the state to watch for.")) }
        if !threshold.isFinite { errors.append(String(localized: "The threshold must be a number.")) }
        if duration > 86_400 { errors.append(String(localized: "Duration must be under one day.")) }
        if cooldown > 7 * 86_400 { errors.append(String(localized: "Cooldown must be under one week.")) }
        return errors
    }
}

/// A value a rule can compare.
public enum RuleValue: Sendable, Hashable {
    case number(Double)
    case text(String)
    case unavailable

    public var number: Double? { if case .number(let v) = self { v } else { nil } }
    public var text: String? {
        switch self {
        case .text(let t): t
        case .number(let n): String(n)
        case .unavailable: nil
        }
    }
    public var isAvailable: Bool { self != .unavailable }
}

public struct RuleEvent: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable, Hashable { case fired, recovered, test }
    public var id = UUID()
    public var ruleID: UUID
    public var ruleName: String
    public var kind: Kind
    public var message: String
    public var severity: RuleSeverity
    public var soundName: String?
    public var date: Date
}

public struct RuleStatus: Sendable, Hashable {
    public var isActive: Bool
    public var conditionSince: Date?
    public var lastFired: Date?
    public var nextEligible: Date?
    public var currentValue: RuleValue
}
