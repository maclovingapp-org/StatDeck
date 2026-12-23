import Foundation

// MARK: - CPU

/// A group of cores that share a performance class (for example "Super", "Performance",
/// or "Efficiency"). Names come from `hw.perflevelN.name`, never from guesswork.
public struct CoreCluster: Sendable, Hashable, Identifiable, Codable {
    public enum Kind: String, Sendable, Hashable, Codable {
        case highest, performance, efficiency, uniform
    }
    public var id: Int            // perflevel index (0 = highest performance)
    public var name: String       // system-provided name
    public var kind: Kind
    public var coreIDs: [Int]     // logical CPU ids

    public init(id: Int, name: String, kind: Kind, coreIDs: [Int]) {
        self.id = id; self.name = name; self.kind = kind; self.coreIDs = coreIDs
    }
}

public struct CoreLoad: Sendable, Hashable, Identifiable {
    public var id: Int
    public var clusterID: Int
    public var user: Double
    public var system: Double
    public var nice: Double
    public var total: Double { min(1, max(0, user + system + nice)) }

    public init(id: Int, clusterID: Int, user: Double, system: Double, nice: Double) {
        self.id = id; self.clusterID = clusterID; self.user = user; self.system = system; self.nice = nice
    }
}

public struct ClusterLoad: Sendable, Hashable, Identifiable {
    public var id: Int { cluster.id }
    public var cluster: CoreCluster
    public var usage: Double
    public var frequencyMHz: Measured<Double>
    public init(cluster: CoreCluster, usage: Double, frequencyMHz: Measured<Double>) {
        self.cluster = cluster; self.usage = usage; self.frequencyMHz = frequencyMHz
    }
}

public struct CPUSnapshot: Sendable, Hashable {
    public var user: Double
    public var system: Double
    public var nice: Double
    public var idle: Double
    public var total: Double { min(1, max(0, user + system + nice)) }
    public var cores: [CoreLoad]
    public var clusters: [ClusterLoad]
    public var loadAverage: [Double]      // 1, 5, 15 minutes
    public var uptime: TimeInterval
    public var logicalCoreCount: Int

    public init(user: Double, system: Double, nice: Double, idle: Double, cores: [CoreLoad],
                clusters: [ClusterLoad], loadAverage: [Double], uptime: TimeInterval, logicalCoreCount: Int) {
        self.user = user; self.system = system; self.nice = nice; self.idle = idle
        self.cores = cores; self.clusters = clusters; self.loadAverage = loadAverage
        self.uptime = uptime; self.logicalCoreCount = logicalCoreCount
    }
}

// MARK: - GPU

public struct GPUDevice: Sendable, Hashable, Identifiable {
    public var id: String               // IORegistry entry id
    public var name: String
    public var utilization: Measured<Double>        // 0...1 "Device Utilization %"
    public var rendererUtilization: Measured<Double>
    public var tilerUtilization: Measured<Double>
    public var memoryInUse: Measured<Double>        // bytes
    public var memoryAllocated: Measured<Double>    // bytes
    public var frequencyMHz: Measured<Double>
    public var powerWatts: Measured<Double>
    public var temperature: Measured<Double>
    public var isIntegrated: Bool

    public init(id: String, name: String, utilization: Measured<Double>, rendererUtilization: Measured<Double>,
                tilerUtilization: Measured<Double>, memoryInUse: Measured<Double>, memoryAllocated: Measured<Double>,
                frequencyMHz: Measured<Double>, powerWatts: Measured<Double>, temperature: Measured<Double>, isIntegrated: Bool) {
        self.id = id; self.name = name; self.utilization = utilization; self.rendererUtilization = rendererUtilization
        self.tilerUtilization = tilerUtilization; self.memoryInUse = memoryInUse; self.memoryAllocated = memoryAllocated
        self.frequencyMHz = frequencyMHz; self.powerWatts = powerWatts; self.temperature = temperature
        self.isIntegrated = isIntegrated
    }
}

public struct GPUSnapshot: Sendable, Hashable {
    public var devices: [GPUDevice]
    public var frameRate: Measured<Double>
    public var primary: GPUDevice? { devices.first }
    public init(devices: [GPUDevice], frameRate: Measured<Double>) {
        self.devices = devices; self.frameRate = frameRate
    }
}

// MARK: - Processes

public struct ProcessSample: Sendable, Hashable, Identifiable {
    public var id: Int32 { pid }
    public var pid: Int32
    public var name: String
    public var executablePath: String?
    /// CPU time consumed per wall second, where 1.0 is one fully busy core.
    public var cpuCores: Double
    public var memoryBytes: UInt64
    public var diskReadPerSecond: Double
    public var diskWritePerSecond: Double
    /// Billed energy per second in nanojoules when the kernel reports it.
    public var energyNanojoulesPerSecond: Double?
    public var wakeupsPerSecond: Double
    /// Another user's or a system process, read through `/bin/ps`: memory is resident size,
    /// and disk, energy and wake-ups are not available.
    public var isSystem: Bool

    public init(pid: Int32, name: String, executablePath: String?, cpuCores: Double, memoryBytes: UInt64,
                diskReadPerSecond: Double, diskWritePerSecond: Double, energyNanojoulesPerSecond: Double?,
                wakeupsPerSecond: Double, isSystem: Bool = false) {
        self.pid = pid; self.name = name; self.executablePath = executablePath; self.cpuCores = cpuCores
        self.memoryBytes = memoryBytes; self.diskReadPerSecond = diskReadPerSecond
        self.diskWritePerSecond = diskWritePerSecond; self.energyNanojoulesPerSecond = energyNanojoulesPerSecond
        self.wakeupsPerSecond = wakeupsPerSecond; self.isSystem = isSystem
    }
}

/// Network traffic of one app (its helper processes included) or one standalone process.
public struct AppNetworkUsage: Sendable, Hashable, Identifiable {
    public var id: String { path ?? name }
    public var name: String
    /// The app bundle, or the executable for standalone processes; used for the icon.
    public var path: String?
    public var inPerSecond: Double
    public var outPerSecond: Double
    public var processCount: Int
    /// Bytes sent and received over the app's current connections; orders idle apps.
    public var totalBytes: UInt64
    public var totalPerSecond: Double { inPerSecond + outPerSecond }

    public init(name: String, path: String?, inPerSecond: Double, outPerSecond: Double, processCount: Int, totalBytes: UInt64 = 0) {
        self.name = name; self.path = path; self.inPerSecond = inPerSecond; self.outPerSecond = outPerSecond
        self.processCount = processCount; self.totalBytes = totalBytes
    }
}

/// GPU use of one app (its helper processes included) or one standalone process.
public struct AppGPUUsage: Sendable, Hashable, Identifiable {
    public var id: String { path ?? name }
    public var name: String
    public var path: String?
    /// GPU time per wall-clock second: 1.0 means the GPU was busy with this app all the time.
    public var fraction: Double
    public var processCount: Int
    /// GPU time used since the app's GPU clients were created; orders idle apps.
    public var totalSeconds: Double

    public init(name: String, path: String?, fraction: Double, processCount: Int, totalSeconds: Double = 0) {
        self.name = name; self.path = path; self.fraction = fraction; self.processCount = processCount
        self.totalSeconds = totalSeconds
    }
}

public struct ProcessSnapshot: Sendable, Hashable {
    public var byCPU: [ProcessSample]
    public var byMemory: [ProcessSample]
    public var byDisk: [ProcessSample]
    public var byEnergy: [ProcessSample]
    public var measuredCount: Int
    /// Processes StatDeck can't read at all (system processes when they are not included).
    public var inaccessibleCount: Int
    /// System processes included through `/bin/ps` (CPU and memory lists only).
    public var systemCount: Int
    public var logicalCoreCount: Int
    /// Apps by network traffic, busiest first; nil until network usage has been measured.
    public var byNetwork: [AppNetworkUsage]?
    /// Apps by GPU use, busiest first; nil until GPU use has been measured.
    public var byGPU: [AppGPUUsage]?

    public init(byCPU: [ProcessSample], byMemory: [ProcessSample], byDisk: [ProcessSample],
                byEnergy: [ProcessSample], measuredCount: Int, inaccessibleCount: Int, logicalCoreCount: Int,
                systemCount: Int = 0, byNetwork: [AppNetworkUsage]? = nil, byGPU: [AppGPUUsage]? = nil) {
        self.byCPU = byCPU; self.byMemory = byMemory; self.byDisk = byDisk; self.byEnergy = byEnergy
        self.measuredCount = measuredCount; self.inaccessibleCount = inaccessibleCount
        self.logicalCoreCount = logicalCoreCount; self.systemCount = systemCount; self.byNetwork = byNetwork
        self.byGPU = byGPU
    }

    public static let empty = ProcessSnapshot(byCPU: [], byMemory: [], byDisk: [], byEnergy: [],
                                              measuredCount: 0, inaccessibleCount: 0, logicalCoreCount: 1)
}

// MARK: - Memory

public enum MemoryPressure: String, Sendable, Hashable, Codable, CaseIterable {
    case normal, warning, critical

    public var displayName: String {
        switch self {
        case .normal: String(localized: "Normal")
        case .warning: String(localized: "Elevated")
        case .critical: String(localized: "Critical")
        }
    }
}

public struct MemorySnapshot: Sendable, Hashable {
    public var physical: UInt64
    public var app: UInt64            // anonymous memory not purgeable
    public var wired: UInt64
    public var compressed: UInt64     // physical pages occupied by the compressor
    public var compressedOriginal: UInt64 // logical bytes stored in the compressor
    public var cachedFiles: UInt64    // file-backed + purgeable
    public var free: UInt64
    public var active: UInt64
    public var inactive: UInt64
    public var speculative: UInt64
    public var purgeable: UInt64
    public var used: UInt64 { app + wired + compressed }
    public var available: UInt64 { physical > used ? physical - used : 0 }
    public var usedFraction: Double { physical == 0 ? 0 : Double(used) / Double(physical) }
    public var pressure: MemoryPressure
    /// 0...1 where higher means more pressure; derived from kernel pressure level and
    /// the proportion of memory that cannot be reclaimed cheaply.
    public var pressureLevel: Double
    public var swapUsed: UInt64
    public var swapTotal: UInt64
    public var pageInsPerSecond: Double
    public var pageOutsPerSecond: Double
    public var swapInsPerSecond: Double
    public var swapOutsPerSecond: Double
    public var compressionsPerSecond: Double
    public var decompressionsPerSecond: Double

    public init(physical: UInt64, app: UInt64, wired: UInt64, compressed: UInt64, compressedOriginal: UInt64,
                cachedFiles: UInt64, free: UInt64, active: UInt64, inactive: UInt64, speculative: UInt64,
                purgeable: UInt64, pressure: MemoryPressure, pressureLevel: Double, swapUsed: UInt64,
                swapTotal: UInt64, pageInsPerSecond: Double, pageOutsPerSecond: Double, swapInsPerSecond: Double,
                swapOutsPerSecond: Double, compressionsPerSecond: Double, decompressionsPerSecond: Double) {
        self.physical = physical; self.app = app; self.wired = wired; self.compressed = compressed
        self.compressedOriginal = compressedOriginal; self.cachedFiles = cachedFiles; self.free = free
        self.active = active; self.inactive = inactive; self.speculative = speculative; self.purgeable = purgeable
        self.pressure = pressure; self.pressureLevel = pressureLevel; self.swapUsed = swapUsed
        self.swapTotal = swapTotal; self.pageInsPerSecond = pageInsPerSecond; self.pageOutsPerSecond = pageOutsPerSecond
        self.swapInsPerSecond = swapInsPerSecond; self.swapOutsPerSecond = swapOutsPerSecond
        self.compressionsPerSecond = compressionsPerSecond; self.decompressionsPerSecond = decompressionsPerSecond
    }
}
