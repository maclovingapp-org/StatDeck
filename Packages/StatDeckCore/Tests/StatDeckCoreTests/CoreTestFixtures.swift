import Foundation
@testable import StatDeckCore

/// Builders for snapshot values used across the deterministic unit tests. Nothing here
/// touches hardware, the network or the user's settings.
enum CoreFixtures {
    static let utc = TimeZone(identifier: "UTC")!

    static var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return calendar
    }

    /// A wall-clock date in the given zone (UTC by default).
    static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0,
                     zone: TimeZone = utc) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))!
    }

    static func temporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("StatDeckCoreTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func cpu(total: Double, load1: Double = 1.0) -> CPUSnapshot {
        CPUSnapshot(user: total, system: 0, nice: 0, idle: max(0, 1 - total), cores: [], clusters: [],
                    loadAverage: [load1, load1, load1], uptime: 3600, logicalCoreCount: 8)
    }

    static func memory(physical: UInt64 = 16 << 30, app: UInt64 = 4 << 30, wired: UInt64 = 2 << 30,
                       compressed: UInt64 = 1 << 30, pressure: MemoryPressure = .normal, swapUsed: UInt64 = 0) -> MemorySnapshot {
        MemorySnapshot(physical: physical, app: app, wired: wired, compressed: compressed, compressedOriginal: compressed * 2,
                       cachedFiles: 3 << 30, free: 1 << 30, active: 5 << 30, inactive: 2 << 30, speculative: 0,
                       purgeable: 0, pressure: pressure, pressureLevel: 0.2, swapUsed: swapUsed, swapTotal: 2 << 30,
                       pageInsPerSecond: 0, pageOutsPerSecond: 0, swapInsPerSecond: 0, swapOutsPerSecond: 0,
                       compressionsPerSecond: 0, decompressionsPerSecond: 0)
    }

    static func battery(percentage: Double, state: ChargeState, timeToEmpty: TimeInterval? = nil,
                        design: Double? = 5000, full: Double? = 4500) -> BatteryInfo {
        BatteryInfo(percentage: percentage, state: state, timeToEmpty: timeToEmpty, timeToFull: nil, cycleCount: 100,
                    designCapacitymAh: design, fullChargeCapacitymAh: full, currentCapacitymAh: nil, condition: nil,
                    voltage: 12, amperage: -1, temperatureCelsius: 30, isOptimizedChargingEngaged: nil,
                    notChargingReason: nil)
    }

    static func power(source: PowerSourceKind, battery: BatteryInfo? = nil,
                      systemPower: Measured<Double> = .unsupported("No PSTR")) -> PowerSnapshot {
        PowerSnapshot(source: source, battery: battery, adapter: nil, ups: [], energyMode: .automatic,
                      isLowPowerModeEnabled: false, thermalState: .nominal, systemPowerWatts: systemPower,
                      adapterInputWatts: .unsupported("No PDTR"))
    }

    static func interface(_ name: String, kind: InterfaceKind, isUp: Bool = true, primary: Bool = false,
                          addresses: [IPAddressInfo] = [], inRate: Double = 0, outRate: Double = 0) -> NetworkInterfaceInfo {
        NetworkInterfaceInfo(bsdName: name, displayName: name, kind: kind, isUp: isUp, isRunning: isUp, hardwareAddress: nil,
                             linkSpeedBitsPerSecond: nil, mtu: nil, addresses: addresses, inBytesPerSecond: inRate,
                             outBytesPerSecond: outRate, totalInBytes: 0, totalOutBytes: 0, isPrimary: primary)
    }

    static func network(reachability: Reachability = .online, interfaces: [NetworkInterfaceInfo] = [],
                        primary: String? = nil, router: String? = nil, dns: [String] = [], vpn: Bool = false) -> NetworkSnapshot {
        NetworkSnapshot(interfaces: interfaces, primaryInterface: primary, router: router, dnsServers: dns,
                        reachability: reachability, isVPNActive: vpn, isExpensive: false, inBytesPerSecond: 0,
                        outBytesPerSecond: 0)
    }

    static func volume(id: String = "vol", name: String = "Macintosh HD", kind: VolumeKind = .internalDisk,
                       total: UInt64, free: UInt64, important: UInt64?, root: Bool = true) -> VolumeInfo {
        VolumeInfo(id: id, name: name, mountPoint: root ? "/" : "/Volumes/\(name)", bsdName: "disk3s1",
                   wholeDiskBSDName: "disk0", fileSystem: "apfs", kind: kind, connection: "Apple Fabric", total: total,
                   free: free, availableForImportantUsage: important, isReadOnly: false, isEncrypted: true,
                   isEjectable: !root, isRootVolume: root, isBrowsable: true)
    }

    static func sensors(soc: Measured<Double> = Measured(55), systemPower: Measured<Double> = .unsupported("n/a"),
                        fans: [FanReading] = [], readings: [SensorReading] = []) -> SensorSnapshot {
        SensorSnapshot(readings: readings, fans: fans, providers: [], socHotspot: soc, cpuPowerWatts: .unsupported("n/a"),
                       gpuPowerWatts: .unsupported("n/a"), anePowerWatts: .unsupported("n/a"),
                       dramPowerWatts: .unsupported("n/a"), systemPowerWatts: systemPower, cpuClusterFrequencies: [:],
                       gpuFrequencyMHz: .unsupported("n/a"))
    }
}
