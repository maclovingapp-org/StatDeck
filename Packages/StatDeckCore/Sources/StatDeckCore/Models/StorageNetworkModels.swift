import Foundation

// MARK: - Storage

public enum VolumeKind: String, Sendable, Hashable, Codable {
    case internalDisk, externalDisk, removable, network, diskImage, virtual, system

    public var displayName: String {
        switch self {
        case .internalDisk: String(localized: "Internal")
        case .externalDisk: String(localized: "External")
        case .removable: String(localized: "Removable")
        case .network: String(localized: "Network")
        case .diskImage: String(localized: "Disk image")
        case .virtual: String(localized: "Virtual")
        case .system: String(localized: "System")
        }
    }
}

/// Space figures for one mounted volume.
///
/// - `free`: bytes the file system reports as immediately free.
/// - `availableForImportantUsage`: what macOS would make available for important
///   writes, including purgeable space it can reclaim (this is what Finder shows).
/// - `purgeable`: the difference between the two, when positive. It is an estimate: macOS
///   decides what to purge and when.
public struct VolumeInfo: Sendable, Hashable, Identifiable {
    public var id: String                // stable identifier: volume UUID, else mount path
    public var name: String
    public var mountPoint: String
    public var bsdName: String?
    public var wholeDiskBSDName: String?
    public var fileSystem: String
    public var kind: VolumeKind
    public var connection: String?       // "Apple Fabric", "USB", "Thunderbolt", "SMB"...
    public var total: UInt64
    public var free: UInt64
    public var availableForImportantUsage: UInt64?
    public var isReadOnly: Bool
    public var isEncrypted: Bool?
    public var isEjectable: Bool
    public var isRootVolume: Bool
    public var isBrowsable: Bool

    public var purgeable: UInt64? {
        guard let important = availableForImportantUsage, important > free else { return nil }
        return important - free
    }
    public var used: UInt64 { total > free ? total - free : 0 }
    public var usedFraction: Double { total == 0 ? 0 : Double(used) / Double(total) }
    public var freeFraction: Double { total == 0 ? 0 : Double(free) / Double(total) }

    public init(id: String, name: String, mountPoint: String, bsdName: String?, wholeDiskBSDName: String?,
                fileSystem: String, kind: VolumeKind, connection: String?, total: UInt64, free: UInt64,
                availableForImportantUsage: UInt64?, isReadOnly: Bool, isEncrypted: Bool?, isEjectable: Bool,
                isRootVolume: Bool, isBrowsable: Bool) {
        self.id = id; self.name = name; self.mountPoint = mountPoint; self.bsdName = bsdName
        self.wholeDiskBSDName = wholeDiskBSDName; self.fileSystem = fileSystem; self.kind = kind
        self.connection = connection; self.total = total; self.free = free
        self.availableForImportantUsage = availableForImportantUsage; self.isReadOnly = isReadOnly
        self.isEncrypted = isEncrypted; self.isEjectable = isEjectable; self.isRootVolume = isRootVolume
        self.isBrowsable = isBrowsable
    }
}

public struct DiskDeviceActivity: Sendable, Hashable, Identifiable {
    public var id: String { bsdName }
    public var bsdName: String
    public var model: String?
    public var isInternal: Bool
    public var readBytesPerSecond: Double
    public var writeBytesPerSecond: Double
    public var readOpsPerSecond: Double
    public var writeOpsPerSecond: Double
    public var totalBytesRead: UInt64
    public var totalBytesWritten: UInt64

    public init(bsdName: String, model: String?, isInternal: Bool, readBytesPerSecond: Double,
                writeBytesPerSecond: Double, readOpsPerSecond: Double, writeOpsPerSecond: Double,
                totalBytesRead: UInt64, totalBytesWritten: UInt64) {
        self.bsdName = bsdName; self.model = model; self.isInternal = isInternal
        self.readBytesPerSecond = readBytesPerSecond; self.writeBytesPerSecond = writeBytesPerSecond
        self.readOpsPerSecond = readOpsPerSecond; self.writeOpsPerSecond = writeOpsPerSecond
        self.totalBytesRead = totalBytesRead; self.totalBytesWritten = totalBytesWritten
    }
}

public struct DiskSnapshot: Sendable, Hashable {
    public var volumes: [VolumeInfo]
    public var devices: [DiskDeviceActivity]
    public var readBytesPerSecond: Double { devices.reduce(0) { $0 + $1.readBytesPerSecond } }
    public var writeBytesPerSecond: Double { devices.reduce(0) { $0 + $1.writeBytesPerSecond } }
    public init(volumes: [VolumeInfo], devices: [DiskDeviceActivity]) {
        self.volumes = volumes; self.devices = devices
    }
}

public enum DiskHealthStatus: String, Sendable, Hashable, Codable {
    case good, attention, failing

    public var displayName: String {
        switch self {
        case .good: String(localized: "Verified")
        case .attention: String(localized: "Needs attention")
        case .failing: String(localized: "Failing")
        }
    }
}

public struct DiskHealth: Sendable, Hashable, Identifiable {
    public var id: String { bsdName }
    public var bsdName: String
    public var model: String?
    public var status: DiskHealthStatus
    public var temperatureCelsius: Double?
    public var percentageUsed: Double?        // endurance consumed (NVMe "Percentage Used")
    public var availableSpare: Double?
    public var availableSpareThreshold: Double?
    public var criticalWarning: UInt8
    public var powerOnHours: Double?
    public var powerCycles: Double?
    public var unsafeShutdowns: Double?
    public var mediaErrors: Double?
    public var bytesRead: Double?
    public var bytesWritten: Double?

    public init(bsdName: String, model: String?, status: DiskHealthStatus, temperatureCelsius: Double?,
                percentageUsed: Double?, availableSpare: Double?, availableSpareThreshold: Double?,
                criticalWarning: UInt8, powerOnHours: Double?, powerCycles: Double?, unsafeShutdowns: Double?,
                mediaErrors: Double?, bytesRead: Double?, bytesWritten: Double?) {
        self.bsdName = bsdName; self.model = model; self.status = status; self.temperatureCelsius = temperatureCelsius
        self.percentageUsed = percentageUsed; self.availableSpare = availableSpare
        self.availableSpareThreshold = availableSpareThreshold; self.criticalWarning = criticalWarning
        self.powerOnHours = powerOnHours; self.powerCycles = powerCycles; self.unsafeShutdowns = unsafeShutdowns
        self.mediaErrors = mediaErrors; self.bytesRead = bytesRead; self.bytesWritten = bytesWritten
    }
}

public struct DiskHealthSnapshot: Sendable, Hashable {
    public var disks: [DiskHealth]
    public var note: Availability
    public init(disks: [DiskHealth], note: Availability) { self.disks = disks; self.note = note }
}

// MARK: - Network

public enum InterfaceKind: String, Sendable, Hashable, Codable {
    case wifi, ethernet, vpn, bridge, bond, cellular, loopback, virtual, thunderbolt, other

    public var displayName: String {
        switch self {
        case .wifi: String(localized: "Wi-Fi")
        case .ethernet: String(localized: "Ethernet")
        case .vpn: String(localized: "VPN")
        case .bridge: String(localized: "Bridge")
        case .bond: String(localized: "Bonded")
        case .cellular: String(localized: "Cellular")
        case .loopback: String(localized: "Loopback")
        case .virtual: String(localized: "Virtual")
        case .thunderbolt: String(localized: "Thunderbolt Bridge")
        case .other: String(localized: "Other")
        }
    }
}

public struct IPAddressInfo: Sendable, Hashable {
    public enum Family: String, Sendable, Hashable, Codable { case v4, v6 }
    public var address: String
    public var family: Family
    public var prefixLength: Int?
    public var isLinkLocal: Bool
    public init(address: String, family: Family, prefixLength: Int?, isLinkLocal: Bool) {
        self.address = address; self.family = family; self.prefixLength = prefixLength; self.isLinkLocal = isLinkLocal
    }
    public var subnetMask: String? {
        guard family == .v4, let p = prefixLength, (0...32).contains(p) else { return nil }
        let mask: UInt32 = p == 0 ? 0 : ~UInt32(0) << (32 - UInt32(p))
        return [24, 16, 8, 0].map { String((mask >> UInt32($0)) & 0xff) }.joined(separator: ".")
    }
}

public struct NetworkInterfaceInfo: Sendable, Hashable, Identifiable {
    public var id: String { bsdName }
    public var bsdName: String
    public var displayName: String
    public var kind: InterfaceKind
    public var isUp: Bool
    public var isRunning: Bool
    public var hardwareAddress: String?
    public var linkSpeedBitsPerSecond: UInt64?
    public var mtu: Int?
    public var addresses: [IPAddressInfo]
    public var inBytesPerSecond: Double
    public var outBytesPerSecond: Double
    public var totalInBytes: UInt64
    public var totalOutBytes: UInt64
    public var isPrimary: Bool

    public init(bsdName: String, displayName: String, kind: InterfaceKind, isUp: Bool, isRunning: Bool,
                hardwareAddress: String?, linkSpeedBitsPerSecond: UInt64?, mtu: Int?, addresses: [IPAddressInfo],
                inBytesPerSecond: Double, outBytesPerSecond: Double, totalInBytes: UInt64, totalOutBytes: UInt64,
                isPrimary: Bool) {
        self.bsdName = bsdName; self.displayName = displayName; self.kind = kind; self.isUp = isUp
        self.isRunning = isRunning; self.hardwareAddress = hardwareAddress
        self.linkSpeedBitsPerSecond = linkSpeedBitsPerSecond; self.mtu = mtu; self.addresses = addresses
        self.inBytesPerSecond = inBytesPerSecond; self.outBytesPerSecond = outBytesPerSecond
        self.totalInBytes = totalInBytes; self.totalOutBytes = totalOutBytes; self.isPrimary = isPrimary
    }
}

public enum Reachability: String, Sendable, Hashable, Codable {
    case online, offline, constrained, unknown

    public var displayName: String {
        switch self {
        case .online: String(localized: "Online")
        case .offline: String(localized: "Offline")
        case .constrained: String(localized: "Limited")
        case .unknown: String(localized: "Unknown")
        }
    }
}

public struct NetworkSnapshot: Sendable, Hashable {
    public var interfaces: [NetworkInterfaceInfo]
    public var primaryInterface: String?
    public var router: String?
    public var dnsServers: [String]
    public var reachability: Reachability
    public var isVPNActive: Bool
    public var isExpensive: Bool
    public var inBytesPerSecond: Double
    public var outBytesPerSecond: Double

    public init(interfaces: [NetworkInterfaceInfo], primaryInterface: String?, router: String?, dnsServers: [String],
                reachability: Reachability, isVPNActive: Bool, isExpensive: Bool, inBytesPerSecond: Double,
                outBytesPerSecond: Double) {
        self.interfaces = interfaces; self.primaryInterface = primaryInterface; self.router = router
        self.dnsServers = dnsServers; self.reachability = reachability; self.isVPNActive = isVPNActive
        self.isExpensive = isExpensive; self.inBytesPerSecond = inBytesPerSecond; self.outBytesPerSecond = outBytesPerSecond
    }

    public var primary: NetworkInterfaceInfo? { interfaces.first { $0.bsdName == primaryInterface } }
}

public struct LatencyResult: Sendable, Hashable, Identifiable {
    public var id: String { target }
    public var target: String
    public var resolvedAddress: String?
    public var roundTripMs: Double?
    public var lossFraction: Double
    public var error: String?
    public init(target: String, resolvedAddress: String?, roundTripMs: Double?, lossFraction: Double, error: String?) {
        self.target = target; self.resolvedAddress = resolvedAddress; self.roundTripMs = roundTripMs
        self.lossFraction = lossFraction; self.error = error
    }
}

public struct LatencySnapshot: Sendable, Hashable {
    public var results: [LatencyResult]
    public init(results: [LatencyResult]) { self.results = results }
}

public struct PublicIPSnapshot: Sendable, Hashable {
    public var ipv4: String?
    public var ipv6: String?
    public var fetchedAt: Date
    public var error: String?
    public init(ipv4: String?, ipv6: String?, fetchedAt: Date, error: String?) {
        self.ipv4 = ipv4; self.ipv6 = ipv6; self.fetchedAt = fetchedAt; self.error = error
    }
}

public struct WiFiSnapshot: Sendable, Hashable {
    public var interfaceName: String
    public var isPoweredOn: Bool
    public var ssid: Measured<String>
    public var bssid: Measured<String>
    public var rssi: Int?
    public var noise: Int?
    public var channel: Int?
    public var channelBand: String?
    public var channelWidth: String?
    public var phyMode: String?
    public var transmitRateMbps: Double?
    public var security: String?
    public var countryCode: String?

    public init(interfaceName: String, isPoweredOn: Bool, ssid: Measured<String>, bssid: Measured<String>, rssi: Int?,
                noise: Int?, channel: Int?, channelBand: String?, channelWidth: String?, phyMode: String?,
                transmitRateMbps: Double?, security: String?, countryCode: String?) {
        self.interfaceName = interfaceName; self.isPoweredOn = isPoweredOn; self.ssid = ssid; self.bssid = bssid
        self.rssi = rssi; self.noise = noise; self.channel = channel; self.channelBand = channelBand
        self.channelWidth = channelWidth; self.phyMode = phyMode; self.transmitRateMbps = transmitRateMbps
        self.security = security; self.countryCode = countryCode
    }

    public var signalToNoise: Int? {
        guard let rssi, let noise else { return nil }
        return rssi - noise
    }
}
