import Foundation

public enum TemperatureUnit: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case celsius, fahrenheit
    public var id: String { rawValue }
    public var symbol: String { self == .celsius ? "°C" : "°F" }
    public var displayName: String {
        self == .celsius ? String(localized: "Celsius (°C)") : String(localized: "Fahrenheit (°F)")
    }
}

/// Storage sizes: decimal matches Finder and drive labels (1 GB = 10⁹ bytes); binary matches
/// many technical tools (1 GiB = 2³⁰ bytes).
public enum StorageStandard: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case decimal, binary
    public var id: String { rawValue }
    public var displayName: String {
        self == .decimal ? String(localized: "Decimal (GB, like Finder)") : String(localized: "Binary (GiB)")
    }
    var base: Double { self == .decimal ? 1000 : 1024 }
}

public enum NetworkRateUnit: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case bytes, bits
    public var id: String { rawValue }
    public var displayName: String {
        self == .bytes ? String(localized: "Bytes per second (MB/s)") : String(localized: "Bits per second (Mb/s)")
    }
}

public struct UnitPreferences: Sendable, Hashable, Codable {
    public var temperature: TemperatureUnit
    public var storage: StorageStandard
    public var networkRate: NetworkRateUnit
    public var networkStandard: StorageStandard
    public var rateDecimals: Int
    public var percentDecimals: Int

    public init(temperature: TemperatureUnit = .celsius, storage: StorageStandard = .decimal,
                networkRate: NetworkRateUnit = .bytes, networkStandard: StorageStandard = .decimal,
                rateDecimals: Int = 1, percentDecimals: Int = 0) {
        self.temperature = temperature; self.storage = storage; self.networkRate = networkRate
        self.networkStandard = networkStandard; self.rateDecimals = rateDecimals; self.percentDecimals = percentDecimals
    }

    public static let `default` = UnitPreferences(
        temperature: Locale.current.measurementSystem == .us ? .fahrenheit : .celsius)
}

/// A formatted number split from its unit so layouts can align digits and keep units steady.
public struct FormattedValue: Sendable, Hashable {
    public var number: String
    public var unit: String
    public init(number: String, unit: String) { self.number = number; self.unit = unit }
    public var text: String { unit.isEmpty ? number : "\(number) \(unit)" }
    public var compact: String { unit.isEmpty ? number : "\(number)\(unit)" }
}

/// Locale-aware, allocation-light formatting used by every surface.
public enum DeckFormat {
    static func number(_ value: Double, decimals: Int) -> String {
        let d = max(0, min(3, decimals))
        return value.formatted(.number.precision(.fractionLength(d)).grouping(.automatic))
    }

    public static func percent(_ fraction: Double, decimals: Int = 0) -> String {
        guard fraction.isFinite else { return "–" }
        return percentParts(fraction, decimals: decimals).compact
    }

    public static func percentParts(_ fraction: Double, decimals: Int = 0) -> FormattedValue {
        guard fraction.isFinite else { return FormattedValue(number: "–", unit: "%") }
        return FormattedValue(number: number(fraction * 100, decimals: decimals), unit: "%")
    }

    private static let decimalUnits = ["B", "KB", "MB", "GB", "TB", "PB"]
    private static let binaryUnits = ["B", "KiB", "MiB", "GiB", "TiB", "PiB"]

    public static func bytesParts(_ bytes: Double, standard: StorageStandard = .decimal, decimals: Int = 1) -> FormattedValue {
        guard bytes.isFinite else { return FormattedValue(number: "–", unit: "") }
        let units = standard == .decimal ? decimalUnits : binaryUnits
        var value = abs(bytes)
        var index = 0
        while value >= standard.base * 0.9995, index < units.count - 1 {
            value /= standard.base
            index += 1
        }
        let d = index == 0 ? 0 : (value >= 100 ? 0 : decimals)
        let sign = bytes < 0 ? "-" : ""
        return FormattedValue(number: sign + number(value, decimals: d), unit: units[index])
    }

    public static func bytes(_ bytes: Double, standard: StorageStandard = .decimal, decimals: Int = 1) -> String {
        bytesParts(bytes, standard: standard, decimals: decimals).text
    }

    public static func bytes(_ bytes: UInt64, standard: StorageStandard = .decimal, decimals: Int = 1) -> String {
        self.bytes(Double(bytes), standard: standard, decimals: decimals)
    }

    public static func rateParts(_ bytesPerSecond: Double, unit: NetworkRateUnit = .bytes,
                                 standard: StorageStandard = .decimal, decimals: Int = 1) -> FormattedValue {
        guard bytesPerSecond.isFinite else { return FormattedValue(number: "–", unit: "") }
        let byteUnits = standard == .decimal ? ["B/s", "KB/s", "MB/s", "GB/s", "TB/s"] : ["B/s", "KiB/s", "MiB/s", "GiB/s", "TiB/s"]
        let bitUnits = standard == .decimal ? ["b/s", "kb/s", "Mb/s", "Gb/s", "Tb/s"] : ["b/s", "Kib/s", "Mib/s", "Gib/s", "Tib/s"]
        var value = max(0, unit == .bits ? bytesPerSecond * 8 : bytesPerSecond)
        let units = unit == .bits ? bitUnits : byteUnits
        var index = 0
        while value >= standard.base * 0.9995, index < units.count - 1 {
            value /= standard.base
            index += 1
        }
        let d = index == 0 ? 0 : (value >= 100 ? 0 : decimals)
        return FormattedValue(number: number(value, decimals: d), unit: units[index])
    }

    public static func rate(_ bytesPerSecond: Double, unit: NetworkRateUnit = .bytes,
                            standard: StorageStandard = .decimal, decimals: Int = 1) -> String {
        rateParts(bytesPerSecond, unit: unit, standard: standard, decimals: decimals).text
    }

    public static func temperatureValue(_ celsius: Double, unit: TemperatureUnit) -> Double {
        unit == .celsius ? celsius : celsius * 9 / 5 + 32
    }

    public static func temperatureParts(_ celsius: Double, unit: TemperatureUnit, decimals: Int = 0) -> FormattedValue {
        guard celsius.isFinite else { return FormattedValue(number: "–", unit: "°") }
        return FormattedValue(number: number(temperatureValue(celsius, unit: unit), decimals: decimals), unit: "°")
    }

    public static func temperature(_ celsius: Double, unit: TemperatureUnit, decimals: Int = 0, showUnitLetter: Bool = false) -> String {
        let parts = temperatureParts(celsius, unit: unit, decimals: decimals)
        return parts.number + (showUnitLetter ? unit.symbol : "°")
    }

    public static func frequency(megahertz: Double) -> String {
        guard megahertz.isFinite else { return "–" }
        if megahertz >= 1000 { return "\(number(megahertz / 1000, decimals: 2)) GHz" }
        return "\(number(megahertz, decimals: 0)) MHz"
    }

    public static func watts(_ watts: Double, decimals: Int = 1) -> String {
        guard watts.isFinite else { return "–" }
        if watts != 0 && abs(watts) < 1 { return "\(number(watts * 1000, decimals: 0)) mW" }
        return "\(number(watts, decimals: decimals)) W"
    }

    public static func rpm(_ rpm: Double) -> String {
        guard rpm.isFinite else { return "–" }
        return "\(number(rpm, decimals: 0)) rpm"
    }

    public static func milliseconds(_ ms: Double) -> String {
        guard ms.isFinite else { return "–" }
        return "\(number(ms, decimals: ms < 10 ? 1 : 0)) ms"
    }

    public static func volts(_ v: Double) -> String { "\(number(v, decimals: 2)) V" }
    public static func amps(_ a: Double) -> String { "\(number(a, decimals: 2)) A" }

    /// "3 d 4 h", "2 h 05 m", "12 m". Formatter creation loads ICU data, so the two
    /// configurations are created once and reused (DateComponentsFormatter is thread-safe).
    private static let durationFormatter: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 2
        formatter.allowedUnits = [.day, .hour, .minute]
        formatter.zeroFormattingBehavior = .dropLeading
        return formatter
    }()
    private static let durationFormatterSeconds: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 3
        formatter.allowedUnits = [.day, .hour, .minute, .second]
        formatter.zeroFormattingBehavior = .dropLeading
        return formatter
    }()

    public static func duration(_ seconds: TimeInterval, includeSeconds: Bool = false) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "–" }
        let total = Int(seconds)
        let components = DateComponents(day: total / 86_400, hour: (total % 86_400) / 3600, minute: (total % 3600) / 60,
                                        second: includeSeconds ? total % 60 : 0)
        return (includeSeconds ? durationFormatterSeconds : durationFormatter).string(from: components) ?? "–"
    }

    /// Fixed-layout representative strings used to reserve stable menu-bar widths.
    public static func widestSample(for kind: WidthSampleKind, preferences: UnitPreferences) -> String {
        switch kind {
        case .percent: return preferences.percentDecimals > 0 ? "100.0%" : "100%"
        case .rate:
            let unit = preferences.networkRate == .bits ? "Mb/s" : (preferences.networkStandard == .binary ? "MiB/s" : "MB/s")
            return preferences.rateDecimals > 0 ? "888.8 \(unit)" : "888 \(unit)"
        case .bytes: return bytes(888.8e9, standard: preferences.storage)
        case .temperature: return preferences.temperature == .celsius ? "188°" : "388°"
        case .watts: return watts(188.8)
        case .rpm: return rpm(8888)          // includes the locale's grouping separator
        case .milliseconds: return milliseconds(888)
        case .frequency: return frequency(megahertz: 8888)
        }
    }

    public enum WidthSampleKind: Sendable { case percent, rate, bytes, temperature, watts, rpm, milliseconds, frequency }
}
