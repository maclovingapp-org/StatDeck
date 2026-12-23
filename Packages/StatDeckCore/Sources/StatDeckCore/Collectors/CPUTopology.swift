import Foundation
import IOKit

/// Discovers core classes from the kernel (`hw.perflevelN.*`) and the device tree
/// (`cluster-type` per logical CPU). Names are always the system-provided names.
public struct CPUTopology: Sendable, Hashable {
    public var clusters: [CoreCluster]
    public var clusterForCore: [Int: Int]
    /// Device-tree cluster letter ("E", "P", "M"...) for each perflevel, used to match
    /// IOReport channel names such as "PCPU3" or "MCPU02".
    public var letterForCluster: [Int: Character]
    public var logicalCoreCount: Int
    public var brandString: String

    public static func discover() -> CPUTopology {
        let logical = Sysctl.int("hw.logicalcpu") ?? ProcessInfo.processInfo.activeProcessorCount
        let brand = Sysctl.string("machdep.cpu.brand_string") ?? "Apple silicon"
        let levels = max(1, Sysctl.int("hw.nperflevels") ?? 1)

        struct Level { var index: Int; var name: String; var count: Int }
        var perf: [Level] = []
        for i in 0..<levels {
            let name = Sysctl.string("hw.perflevel\(i).name") ?? String(localized: "Cores")
            let count = Sysctl.int("hw.perflevel\(i).logicalcpu") ?? 0
            perf.append(Level(index: i, name: name, count: count))
        }

        // Device tree: logical-cpu-id → cluster-type letter.
        var letterForCPU: [Int: Character] = [:]
        if let cpus = IORegistry.deviceTreeEntry(path: "/cpus") {
            defer { IOObjectRelease(cpus) }
            var iterator: io_iterator_t = 0
            if IORegistryEntryGetChildIterator(cpus, kIODeviceTreePlane, &iterator) == KERN_SUCCESS {
                defer { IOObjectRelease(iterator) }
                while case let child = IOIteratorNext(iterator), child != 0 {
                    defer { IOObjectRelease(child) }
                    guard let props = IORegistry.properties(of: child),
                          let id = (props["logical-cpu-id"] as? NSNumber)?.intValue,
                          let typeData = props["cluster-type"] as? Data,
                          let first = typeData.first, first != 0 else { continue }
                    letterForCPU[id] = Character(UnicodeScalar(first))
                }
            }
        }

        var clusters: [CoreCluster] = []
        var clusterForCore: [Int: Int] = [:]
        var letterForCluster: [Int: Character] = [:]

        func kind(for level: Level) -> CoreCluster.Kind {
            if levels == 1 { return .uniform }
            let lower = level.name.lowercased()
            if lower.contains("efficien") { return .efficiency }
            if lower.contains("super") { return .highest }
            if lower.contains("perform") { return .performance }
            return level.index == 0 ? .highest : .efficiency
        }

        // Group logical CPUs by letter and match groups to perflevels by core count and rank.
        let rank: [Character: Int] = ["P": 3, "M": 2, "E": 1]
        let groups = Dictionary(grouping: letterForCPU.keys.sorted(), by: { letterForCPU[$0]! })
        let orderedLetters = groups.keys.sorted { (rank[$0] ?? 0, groups[$0]!.count) > (rank[$1] ?? 0, groups[$1]!.count) }
        let countsMatch = orderedLetters.count == perf.count &&
            zip(orderedLetters, perf).allSatisfy { groups[$0.0]!.count == $0.1.count }

        if countsMatch {
            for (letter, level) in zip(orderedLetters, perf) {
                let ids = groups[letter]!.sorted()
                clusters.append(CoreCluster(id: level.index, name: level.name, kind: kind(for: level), coreIDs: ids))
                ids.forEach { clusterForCore[$0] = level.index }
                letterForCluster[level.index] = letter
            }
        } else {
            // Fallback: the kernel numbers lower-performance clusters first.
            var next = 0
            for level in perf.reversed() {
                let ids = Array(next..<min(logical, next + level.count))
                next += level.count
                clusters.append(CoreCluster(id: level.index, name: level.name, kind: kind(for: level), coreIDs: ids))
                ids.forEach { clusterForCore[$0] = level.index }
            }
            clusters.sort { $0.id < $1.id }
            if clusterForCore.isEmpty {
                let ids = Array(0..<logical)
                clusters = [CoreCluster(id: 0, name: String(localized: "Cores"), kind: .uniform, coreIDs: ids)]
                ids.forEach { clusterForCore[$0] = 0 }
            }
        }

        return CPUTopology(clusters: clusters.sorted { $0.id < $1.id }, clusterForCore: clusterForCore,
                           letterForCluster: letterForCluster, logicalCoreCount: logical, brandString: brand)
    }
}

/// Typed sysctl reads.
public enum Sysctl {
    public static func int(_ name: String) -> Int? {
        var value: Int64 = 0
        var size = MemoryLayout<Int64>.size
        if sysctlbyname(name, &value, &size, nil, 0) == 0 {
            return size == 4 ? Int(Int32(truncatingIfNeeded: value)) : Int(value)
        }
        return nil
    }

    public static func uint64(_ name: String) -> UInt64? {
        var value: UInt64 = 0
        var size = MemoryLayout<UInt64>.size
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? value : nil
    }

    public static func string(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cBuffer: buffer)
    }

    public static func bootTime() -> Date? {
        var tv = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &tv, &size, nil, 0) == 0 else { return nil }
        return Date(timeIntervalSince1970: Double(tv.tv_sec) + Double(tv.tv_usec) / 1_000_000)
    }
}
