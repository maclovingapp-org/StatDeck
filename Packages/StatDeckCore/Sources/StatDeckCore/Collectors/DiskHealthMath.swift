import Foundation
import IOKit
import CStatDeckNative

/// Raw NVMe values, decoupled from the C struct for testing.
public struct NVMeHealthValues: Sendable, Hashable {
    public var criticalWarning: UInt8
    public var temperatureKelvin: Double
    public var availableSpare: UInt8
    public var availableSpareThreshold: UInt8
    public var percentageUsed: UInt8
    public var dataUnitsRead: Double
    public var dataUnitsWritten: Double
    public var powerCycles: Double
    public var powerOnHours: Double
    public var unsafeShutdowns: Double
    public var mediaErrors: Double

    public init(criticalWarning: UInt8, temperatureKelvin: Double, availableSpare: UInt8, availableSpareThreshold: UInt8,
                percentageUsed: UInt8, dataUnitsRead: Double, dataUnitsWritten: Double, powerCycles: Double,
                powerOnHours: Double, unsafeShutdowns: Double, mediaErrors: Double) {
        self.criticalWarning = criticalWarning; self.temperatureKelvin = temperatureKelvin
        self.availableSpare = availableSpare; self.availableSpareThreshold = availableSpareThreshold
        self.percentageUsed = percentageUsed; self.dataUnitsRead = dataUnitsRead; self.dataUnitsWritten = dataUnitsWritten
        self.powerCycles = powerCycles; self.powerOnHours = powerOnHours; self.unsafeShutdowns = unsafeShutdowns
        self.mediaErrors = mediaErrors
    }
}

struct SDNVMeHealthBox {
    var value = NVMeHealthValues(criticalWarning: 0, temperatureKelvin: 0, availableSpare: 0, availableSpareThreshold: 0,
                                 percentageUsed: 0, dataUnitsRead: 0, dataUnitsWritten: 0, powerCycles: 0,
                                 powerOnHours: 0, unsafeShutdowns: 0, mediaErrors: 0)

    mutating func read(_ service: io_service_t) -> Bool {
        var raw = SDNVMeHealth()
        guard sd_nvme_read_health(service, &raw) == 0 else { return false }
        value = NVMeHealthValues(
            criticalWarning: raw.criticalWarning, temperatureKelvin: raw.temperatureKelvin,
            availableSpare: raw.availableSpare, availableSpareThreshold: raw.availableSpareThreshold,
            percentageUsed: raw.percentageUsed, dataUnitsRead: raw.dataUnitsRead, dataUnitsWritten: raw.dataUnitsWritten,
            powerCycles: raw.powerCycles, powerOnHours: raw.powerOnHours, unsafeShutdowns: raw.unsafeShutdowns,
            mediaErrors: raw.mediaErrors)
        return true
    }
}

public enum DiskHealthMath {
    /// NVMe "data units" are thousands of 512-byte blocks.
    public static let bytesPerDataUnit: Double = 512_000

    public static func health(from v: NVMeHealthValues, bsdName: String, model: String?) -> DiskHealth {
        let celsius = v.temperatureKelvin - 273.15
        let temperature = SensorKind.temperature.saneRange.contains(celsius) && v.temperatureKelvin > 0 ? celsius : nil
        let status = status(for: v)
        return DiskHealth(
            bsdName: bsdName, model: model, status: status, temperatureCelsius: temperature,
            percentageUsed: Double(v.percentageUsed) / 100,
            availableSpare: Double(v.availableSpare) / 100,
            availableSpareThreshold: Double(v.availableSpareThreshold) / 100,
            criticalWarning: v.criticalWarning, powerOnHours: v.powerOnHours, powerCycles: v.powerCycles,
            unsafeShutdowns: v.unsafeShutdowns, mediaErrors: v.mediaErrors,
            bytesRead: v.dataUnitsRead * bytesPerDataUnit, bytesWritten: v.dataUnitsWritten * bytesPerDataUnit)
    }

    /// Critical-warning bits or spare below threshold mean failing; heavy wear or media
    /// errors mean the drive needs attention.
    public static func status(for v: NVMeHealthValues) -> DiskHealthStatus {
        if v.criticalWarning != 0 { return .failing }
        if v.availableSpareThreshold > 0, v.availableSpare < v.availableSpareThreshold { return .failing }
        if v.percentageUsed >= 90 || v.mediaErrors > 0 { return .attention }
        return .good
    }

    public static func criticalWarningDescriptions(_ bits: UInt8) -> [String] {
        var result: [String] = []
        if bits & 0x01 != 0 { result.append(String(localized: "Available spare is below threshold")) }
        if bits & 0x02 != 0 { result.append(String(localized: "Temperature is outside the safe range")) }
        if bits & 0x04 != 0 { result.append(String(localized: "Reliability is degraded by media errors")) }
        if bits & 0x08 != 0 { result.append(String(localized: "Media is in read-only mode")) }
        if bits & 0x10 != 0 { result.append(String(localized: "Volatile memory backup has failed")) }
        return result
    }
}
