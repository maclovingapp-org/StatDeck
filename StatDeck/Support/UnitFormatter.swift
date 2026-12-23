import Foundation
import StatDeckCore

/// Formatting bound to the user's unit preferences.
struct UnitFormatter: Sendable, Equatable {
    var units: UnitPreferences
    var temperatureDecimals: Int = 0

    func percent(_ fraction: Double?) -> String {
        guard let fraction else { return "–" }
        return DeckFormat.percent(fraction, decimals: units.percentDecimals)
    }

    func percentParts(_ fraction: Double) -> FormattedValue {
        DeckFormat.percentParts(fraction, decimals: units.percentDecimals)
    }

    /// Memory is always shown in binary units (48 GiB of RAM is 48 GiB, not 51.5 GB).
    func memory(_ value: UInt64) -> String { DeckFormat.bytes(Double(value), standard: .binary) }
    func memory(_ value: Double) -> String { DeckFormat.bytes(value, standard: .binary) }
    func memoryParts(_ value: Double) -> FormattedValue { DeckFormat.bytesParts(value, standard: .binary) }

    func bytes(_ value: UInt64) -> String { DeckFormat.bytes(value, standard: units.storage) }
    func bytes(_ value: Double) -> String { DeckFormat.bytes(value, standard: units.storage) }
    func bytesParts(_ value: Double) -> FormattedValue { DeckFormat.bytesParts(value, standard: units.storage) }

    func rate(_ bytesPerSecond: Double) -> String {
        DeckFormat.rate(bytesPerSecond, unit: units.networkRate, standard: units.networkStandard, decimals: units.rateDecimals)
    }

    func rateParts(_ bytesPerSecond: Double) -> FormattedValue {
        DeckFormat.rateParts(bytesPerSecond, unit: units.networkRate, standard: units.networkStandard, decimals: units.rateDecimals)
    }

    /// Disk throughput is always bytes-based.
    func diskRate(_ bytesPerSecond: Double) -> String {
        DeckFormat.rate(bytesPerSecond, unit: .bytes, standard: units.storage, decimals: units.rateDecimals)
    }

    func temperature(_ celsius: Double?) -> String {
        guard let celsius else { return "–" }
        return DeckFormat.temperature(celsius, unit: units.temperature, decimals: temperatureDecimals)
    }

    func temperatureParts(_ celsius: Double) -> FormattedValue {
        var parts = DeckFormat.temperatureParts(celsius, unit: units.temperature, decimals: temperatureDecimals)
        parts.unit = units.temperature.symbol
        return parts
    }

    func sensor(_ reading: SensorReading) -> String {
        switch reading.kind {
        case .temperature: temperature(reading.value)
        case .fan: DeckFormat.rpm(reading.value)
        case .voltage: DeckFormat.volts(reading.value)
        case .current: DeckFormat.amps(reading.value)
        case .power: DeckFormat.watts(reading.value)
        case .frequency: DeckFormat.frequency(megahertz: reading.value)
        }
    }

    func weatherTemperature(_ celsius: Double) -> String {
        DeckFormat.temperature(celsius, unit: units.temperature, decimals: 0)
    }

    func wind(_ kmh: Double?, unit: WeatherSettings.WindUnit) -> String {
        guard let kmh else { return "–" }
        let value: Double = switch unit {
        case .kmh: kmh
        case .mph: WeatherUnits.mph(fromKmh: kmh)
        case .ms: WeatherUnits.metersPerSecond(fromKmh: kmh)
        case .knots: kmh / 1.852
        }
        return "\(value.formatted(.number.precision(.fractionLength(0)))) \(unit.displayName)"
    }

    func precipitation(_ mm: Double?, unit: WeatherSettings.PrecipitationUnit) -> String {
        guard let mm else { return "–" }
        return unit == .millimeters
            ? "\(mm.formatted(.number.precision(.fractionLength(1)))) mm"
            : "\(WeatherUnits.inches(fromMillimeters: mm).formatted(.number.precision(.fractionLength(2)))) in"
    }

    func pressure(_ hPa: Double?, unit: WeatherSettings.PressureUnit) -> String {
        guard let hPa else { return "–" }
        return unit == .hectopascals
            ? "\(hPa.formatted(.number.precision(.fractionLength(0)))) hPa"
            : "\(WeatherUnits.inHg(fromHectopascals: hPa).formatted(.number.precision(.fractionLength(2)))) inHg"
    }

    func distance(_ meters: Double?) -> String {
        guard let meters else { return "–" }
        let measurement = Measurement(value: meters, unit: UnitLength.meters)
        return measurement.formatted(.measurement(width: .abbreviated, usage: .road, numberFormatStyle: .number.precision(.fractionLength(0))))
    }

    /// Process CPU in the user's chosen scale.
    func processCPU(_ cores: Double, logicalCores: Int, scale: ProcessCPUScale) -> String {
        let fraction = scale == .singleCore ? cores : cores / Double(max(1, logicalCores))
        return DeckFormat.percent(fraction, decimals: fraction < 0.1 ? 1 : 0)
    }
}

extension Date {
    var relativeDescription: String {
        formatted(.relative(presentation: .named, unitsStyle: .abbreviated))
    }
}
