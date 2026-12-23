import Foundation

/// Identifies one persisted time series, e.g. "cpu.total" or "sensor.fan.0".
public struct SeriesKey: RawRepresentable, Hashable, Sendable, Codable, ExpressibleByStringLiteral, CustomStringConvertible {
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ raw: String) { self.rawValue = raw }
    public init(stringLiteral value: String) { self.rawValue = value }
    public var description: String { rawValue }

    public static let cpuTotal: SeriesKey = "cpu.total"
    public static let cpuUser: SeriesKey = "cpu.user"
    public static let cpuSystem: SeriesKey = "cpu.system"
    public static let cpuLoad1: SeriesKey = "cpu.load1"
    public static func cpuCluster(_ id: Int) -> SeriesKey { SeriesKey("cpu.cluster.\(id)") }
    public static let gpuUtilization: SeriesKey = "gpu.util"
    public static let gpuPower: SeriesKey = "gpu.power"
    public static let memoryUsed: SeriesKey = "mem.used"
    public static let memoryPressure: SeriesKey = "mem.pressure"
    public static let memorySwap: SeriesKey = "mem.swap"
    public static let memoryCompressed: SeriesKey = "mem.compressed"
    public static let diskRead: SeriesKey = "disk.read"
    public static let diskWrite: SeriesKey = "disk.write"
    public static func diskFree(_ volumeID: String) -> SeriesKey { SeriesKey("disk.free.\(volumeID)") }
    public static let networkIn: SeriesKey = "net.in"
    public static let networkOut: SeriesKey = "net.out"
    public static func latency(_ target: String) -> SeriesKey { SeriesKey("latency.\(target)") }
    public static let socTemperature: SeriesKey = "sensor.soc"
    public static let systemPower: SeriesKey = "sensor.power.system"
    public static func fan(_ id: Int) -> SeriesKey { SeriesKey("sensor.fan.\(id)") }
    public static func sensor(_ id: String) -> SeriesKey { SeriesKey("sensor.id.\(id)") }
    public static let batteryLevel: SeriesKey = "power.battery"
    public static let batteryWatts: SeriesKey = "power.battery.watts"
}

/// Persisted resolutions. Each tier stores averaged buckets with min/max envelopes.
public enum HistoryTier: Int, Sendable, CaseIterable {
    case fine = 1, medium = 2, coarse = 3

    public var bucketSeconds: Double {
        switch self {
        case .fine: 10
        case .medium: 120
        case .coarse: 900
        }
    }

    /// Documented retention policy.
    public var retention: TimeInterval {
        switch self {
        case .fine: 12 * 3600
        case .medium: 3 * 86_400
        case .coarse: 28 * 86_400
        }
    }
}

public enum HistoryRange: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case tenMinutes, oneHour, threeHours, sixHours, twelveHours, oneDay, threeDays, sevenDays, fourteenDays, twentyEightDays

    public var id: String { rawValue }

    public var duration: TimeInterval {
        switch self {
        case .tenMinutes: 600
        case .oneHour: 3600
        case .threeHours: 3 * 3600
        case .sixHours: 6 * 3600
        case .twelveHours: 12 * 3600
        case .oneDay: 86_400
        case .threeDays: 3 * 86_400
        case .sevenDays: 7 * 86_400
        case .fourteenDays: 14 * 86_400
        case .twentyEightDays: 28 * 86_400
        }
    }

    /// nil = the in-memory live buffer.
    public var tier: HistoryTier? {
        switch self {
        case .tenMinutes: nil
        case .oneHour, .threeHours, .sixHours, .twelveHours: .fine
        case .oneDay, .threeDays: .medium
        case .sevenDays, .fourteenDays, .twentyEightDays: .coarse
        }
    }

    public var shortLabel: String {
        switch self {
        case .tenMinutes: String(localized: "10m")
        case .oneHour: String(localized: "1h")
        case .threeHours: String(localized: "3h")
        case .sixHours: String(localized: "6h")
        case .twelveHours: String(localized: "12h")
        case .oneDay: String(localized: "1d")
        case .threeDays: String(localized: "3d")
        case .sevenDays: String(localized: "7d")
        case .fourteenDays: String(localized: "14d")
        case .twentyEightDays: String(localized: "28d")
        }
    }

    public var accessibilityLabel: String {
        switch self {
        case .tenMinutes: String(localized: "Last 10 minutes")
        case .oneHour: String(localized: "Last hour")
        case .threeHours: String(localized: "Last 3 hours")
        case .sixHours: String(localized: "Last 6 hours")
        case .twelveHours: String(localized: "Last 12 hours")
        case .oneDay: String(localized: "Last day")
        case .threeDays: String(localized: "Last 3 days")
        case .sevenDays: String(localized: "Last 7 days")
        case .fourteenDays: String(localized: "Last 14 days")
        case .twentyEightDays: String(localized: "Last 28 days")
        }
    }

    /// Gap threshold used to break chart lines (sleep, pauses, disabled collectors).
    public var maximumGap: TimeInterval {
        if let tier { return tier.bucketSeconds * 3.5 }
        return 12
    }
}

public struct RuleEventRecord: Sendable, Hashable, Identifiable, Codable {
    public var id: Int64
    public var ruleID: UUID
    public var ruleName: String
    public var kind: String          // "fired", "recovered", "test"
    public var message: String
    public var date: Date

    public init(id: Int64, ruleID: UUID, ruleName: String, kind: String, message: String, date: Date) {
        self.id = id; self.ruleID = ruleID; self.ruleName = ruleName; self.kind = kind; self.message = message; self.date = date
    }
}

public struct HistoryStatistics: Sendable, Hashable {
    public var seriesCount: Int
    public var rowCount: Int
    public var fileSizeBytes: UInt64
    public var droppedRows: Int
    public var oldestSample: Date?
}
