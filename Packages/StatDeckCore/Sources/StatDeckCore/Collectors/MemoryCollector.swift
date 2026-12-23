import Foundation
import Darwin

/// Virtual-memory statistics from `host_statistics64`, swap from `vm.swapusage`, and the
/// kernel's own pressure level from `kern.memorystatus_vm_pressure_level`.
public actor MemoryCollector: MetricCollector {
    public nonisolated let domain: MetricDomain = .memory
    private var rates = RateTracker<String>(maximumGap: 60)
    private let physical: UInt64
    private let pageSize: UInt64

    public init() {
        physical = Sysctl.uint64("hw.memsize") ?? ProcessInfo.processInfo.physicalMemory
        var size: vm_size_t = 0
        host_page_size(mach_host_self(), &size)
        pageSize = UInt64(size == 0 ? 16_384 : size)
    }

    public func resetBaseline() { rates.removeAll() }

    public func collect(at instant: SampleInstant) async -> DomainSample? {
        guard let vm = Self.readVMStatistics() else { return nil }
        let swap = Self.readSwap()
        let kernelLevel = Sysctl.int("kern.memorystatus_vm_pressure_level") ?? 1
        let t = instant.monotonic

        let figures = MemoryMath.figures(vm: vm, pageSize: pageSize, physical: physical)
        let pressure = MemoryMath.pressure(kernelLevel: kernelLevel)
        let level = MemoryMath.pressureLevel(kernelLevel: kernelLevel, figures: figures, physical: physical,
                                              swapUsed: swap.used)

        func rate(_ key: String, _ pages: UInt64) -> Double {
            (rates.rate(for: key, value: pages, at: t) ?? 0) * Double(pageSize)
        }
        func eventRate(_ key: String, _ count: UInt64) -> Double {
            rates.rate(for: key, value: count, at: t) ?? 0
        }

        return .memory(MemorySnapshot(
            physical: physical, app: figures.app, wired: figures.wired, compressed: figures.compressed,
            compressedOriginal: figures.compressedOriginal, cachedFiles: figures.cachedFiles, free: figures.free,
            active: figures.active, inactive: figures.inactive, speculative: figures.speculative,
            purgeable: figures.purgeable, pressure: pressure, pressureLevel: level,
            swapUsed: swap.used, swapTotal: swap.total,
            pageInsPerSecond: rate("pageins", vm.pageins),
            pageOutsPerSecond: rate("pageouts", vm.pageouts),
            swapInsPerSecond: rate("swapins", vm.swapins),
            swapOutsPerSecond: rate("swapouts", vm.swapouts),
            compressionsPerSecond: eventRate("compressions", vm.compressions),
            decompressionsPerSecond: eventRate("decompressions", vm.decompressions)))
    }

    static func readVMStatistics() -> VMCounters? {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return VMCounters(
            free: UInt64(stats.free_count), active: UInt64(stats.active_count), inactive: UInt64(stats.inactive_count),
            wired: UInt64(stats.wire_count), speculative: UInt64(stats.speculative_count),
            purgeable: UInt64(stats.purgeable_count), externalPages: UInt64(stats.external_page_count),
            internalPages: UInt64(stats.internal_page_count), compressor: UInt64(stats.compressor_page_count),
            compressedLogical: UInt64(stats.total_uncompressed_pages_in_compressor),
            throttled: UInt64(stats.throttled_count),
            pageins: stats.pageins, pageouts: stats.pageouts, swapins: stats.swapins, swapouts: stats.swapouts,
            compressions: stats.compressions, decompressions: stats.decompressions)
    }

    static func readSwap() -> (used: UInt64, total: UInt64) {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else { return (0, 0) }
        return (usage.xsu_used, usage.xsu_total)
    }
}

/// Raw page counts, as reported by the kernel.
public struct VMCounters: Sendable, Hashable {
    public var free, active, inactive, wired, speculative, purgeable, externalPages, internalPages, compressor,
               compressedLogical, throttled: UInt64
    public var pageins, pageouts, swapins, swapouts, compressions, decompressions: UInt64

    public init(free: UInt64, active: UInt64, inactive: UInt64, wired: UInt64, speculative: UInt64, purgeable: UInt64,
                externalPages: UInt64, internalPages: UInt64, compressor: UInt64, compressedLogical: UInt64, throttled: UInt64,
                pageins: UInt64, pageouts: UInt64, swapins: UInt64, swapouts: UInt64, compressions: UInt64,
                decompressions: UInt64) {
        self.free = free; self.active = active; self.inactive = inactive; self.wired = wired
        self.speculative = speculative; self.purgeable = purgeable; self.externalPages = externalPages; self.internalPages = internalPages
        self.compressor = compressor; self.compressedLogical = compressedLogical; self.throttled = throttled
        self.pageins = pageins; self.pageouts = pageouts; self.swapins = swapins; self.swapouts = swapouts
        self.compressions = compressions; self.decompressions = decompressions
    }
}

/// Memory categories using the same definitions as Activity Monitor:
/// App = internal − purgeable, Cached files = external + purgeable, Used = App + Wired + Compressed.
public enum MemoryMath {
    public struct Figures: Sendable, Hashable {
        public var app, wired, compressed, compressedOriginal, cachedFiles, free, active, inactive, speculative, purgeable: UInt64
    }

    public static func figures(vm: VMCounters, pageSize: UInt64, physical: UInt64) -> Figures {
        let appPages = vm.internalPages > vm.purgeable ? vm.internalPages - vm.purgeable : 0
        let cachedPages = vm.externalPages + vm.purgeable
        let free = vm.free
        return Figures(app: appPages * pageSize, wired: vm.wired * pageSize, compressed: vm.compressor * pageSize,
                       compressedOriginal: vm.compressedLogical * pageSize, cachedFiles: cachedPages * pageSize,
                       free: free * pageSize, active: vm.active * pageSize, inactive: vm.inactive * pageSize,
                       speculative: vm.speculative * pageSize, purgeable: vm.purgeable * pageSize)
    }

    /// Kernel levels: 1 = normal, 2 = warning, 4 = critical.
    public static func pressure(kernelLevel: Int) -> MemoryPressure {
        switch kernelLevel {
        case 4...: .critical
        case 2, 3: .warning
        default: .normal
        }
    }

    /// A continuous 0...1 indicator for graphs. It never contradicts the kernel's level:
    /// normal stays below 0.5, warning is 0.5–0.8, critical is 0.8–1.
    public static func pressureLevel(kernelLevel: Int, figures: Figures, physical: UInt64, swapUsed: UInt64) -> Double {
        guard physical > 0 else { return 0 }
        let unreclaimable = Double(figures.app + figures.wired + figures.compressed) / Double(physical)
        let swapFactor = min(1, Double(swapUsed) / Double(physical))
        let within = min(1, max(0, unreclaimable * 0.85 + swapFactor * 0.15))
        switch pressure(kernelLevel: kernelLevel) {
        case .normal: return within * 0.49
        case .warning: return 0.5 + within * 0.3
        case .critical: return 0.8 + within * 0.2
        }
    }
}
