import Foundation
import Darwin

/// Per-core tick counters from `host_processor_info`, converted to utilisation from deltas.
public actor CPUCollector: MetricCollector {
    public nonisolated let domain: MetricDomain = .cpu
    public nonisolated let topology: CPUTopology
    private let telemetry: PowerTelemetry?
    private var previousTicks: [[UInt32]]?

    public init(topology: CPUTopology = .discover(), telemetry: PowerTelemetry?) {
        self.topology = topology
        self.telemetry = telemetry
    }

    public func resetBaseline() { previousTicks = nil }

    public func collect(at instant: SampleInstant) async -> DomainSample? {
        guard let ticks = Self.readTicks() else { return nil }
        defer { previousTicks = ticks }
        guard let previous = previousTicks, previous.count == ticks.count else { return nil }

        let loads = CPULoadMath.coreLoads(previous: previous, current: ticks, clusterForCore: topology.clusterForCore)
        guard !loads.isEmpty else { return nil }
        let aggregate = CPULoadMath.aggregate(loads)

        let telemetryReading = await telemetry?.reading()
        var clusters: [ClusterLoad] = []
        for cluster in topology.clusters {
            let members = loads.filter { $0.clusterID == cluster.id }
            let usage = members.isEmpty ? 0 : members.reduce(0) { $0 + $1.total } / Double(members.count)
            var frequency: Measured<Double> = .unsupported(String(localized: "CPU frequency is not exposed on this Mac."))
            if let reading = telemetryReading {
                if let letter = topology.letterForCluster[cluster.id], let mhz = reading.clusterFrequencyMHz[letter] {
                    frequency = Measured(mhz, reading.clusterFrequencyNote)
                } else if !reading.clusterFrequencyNote.isUsable {
                    frequency = Measured(nil, reading.clusterFrequencyNote)
                } else {
                    frequency = .unavailable(String(localized: "This cluster was idle for the whole sample."))
                }
            }
            clusters.append(ClusterLoad(cluster: cluster, usage: usage, frequencyMHz: frequency))
        }

        var load = [Double](repeating: 0, count: 3)
        _ = getloadavg(&load, 3)
        let uptime = Sysctl.bootTime().map { max(0, instant.wall.timeIntervalSince($0)) } ?? ProcessInfo.processInfo.systemUptime

        return .cpu(CPUSnapshot(user: aggregate.user, system: aggregate.system, nice: aggregate.nice, idle: aggregate.idle,
                                cores: loads, clusters: clusters, loadAverage: load, uptime: uptime,
                                logicalCoreCount: topology.logicalCoreCount))
    }

    /// Reads [user, system, idle, nice] ticks per logical CPU.
    static func readTicks() -> [[UInt32]]? {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let result = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount)
        guard result == KERN_SUCCESS, let info else { return nil }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)), vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }
        var ticks: [[UInt32]] = []
        ticks.reserveCapacity(Int(count))
        let stride = Int(CPU_STATE_MAX)
        for cpu in 0..<Int(count) {
            let base = cpu * stride
            ticks.append([
                UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]),
                UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]),
                UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]),
                UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)]),
            ])
        }
        return ticks
    }
}

/// Pure tick arithmetic, separated for testing.
public enum CPULoadMath {
    public static func coreLoads(previous: [[UInt32]], current: [[UInt32]], clusterForCore: [Int: Int]) -> [CoreLoad] {
        var loads: [CoreLoad] = []
        loads.reserveCapacity(current.count)
        for (index, (old, new)) in zip(previous, current).enumerated() {
            guard old.count == 4, new.count == 4 else { continue }
            var deltas = [Double](repeating: 0, count: 4)
            var valid = true
            for i in 0..<4 {
                guard let d = CounterMath.delta(previous: UInt64(old[i]), current: UInt64(new[i]), width: .bits32) else {
                    valid = false; break
                }
                deltas[i] = Double(d)
            }
            guard valid else { continue }
            let total = deltas.reduce(0, +)
            guard total > 0 else {
                loads.append(CoreLoad(id: index, clusterID: clusterForCore[index] ?? 0, user: 0, system: 0, nice: 0))
                continue
            }
            loads.append(CoreLoad(id: index, clusterID: clusterForCore[index] ?? 0,
                                  user: deltas[0] / total, system: deltas[1] / total, nice: deltas[3] / total))
        }
        return loads
    }

    public static func aggregate(_ loads: [CoreLoad]) -> (user: Double, system: Double, nice: Double, idle: Double) {
        guard !loads.isEmpty else { return (0, 0, 0, 1) }
        let n = Double(loads.count)
        let user = loads.reduce(0) { $0 + $1.user } / n
        let system = loads.reduce(0) { $0 + $1.system } / n
        let nice = loads.reduce(0) { $0 + $1.nice } / n
        return (user, system, nice, max(0, 1 - user - system - nice))
    }
}
