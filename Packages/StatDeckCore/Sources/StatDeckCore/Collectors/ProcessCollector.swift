import Foundation
import Darwin

/// Per-process CPU, memory, disk and energy from `proc_pid_rusage`.
///
/// macOS only lets an unprivileged process read resource usage for processes owned by the
/// same user. Other processes (root daemons, other users) are counted and reported as
/// inaccessible rather than estimated, unless the user includes system processes: then their
/// CPU time and resident memory come from `/bin/ps` (see `SystemProcessTable`).
public actor ProcessCollector: MetricCollector {
    public nonisolated let domain: MetricDomain = .processes
    /// `ps` and `nettop` are other programs: if one is slow to answer, only the process lists
    /// wait for it, not every other measurement.
    public nonisolated var isSlow: Bool { true }

    private struct Baseline: Sendable {
        var cpuTime: UInt64          // nanoseconds
        var diskRead: UInt64
        var diskWrite: UInt64
        var energy: UInt64
        var wakeups: UInt64
        var time: Double
        /// When the process started. A different value means the PID now belongs to another process.
        var started: UInt64
    }
    private struct Identity: Sendable { var name: String; var path: String? }

    private var baselines: [Int32: Baseline] = [:]
    private var identities: [Int32: Identity] = [:]
    private let logicalCores: Int
    private let listLength: Int
    private let timebase: (numer: UInt64, denom: UInt64)

    public typealias SystemTableReader = @Sendable () async -> [SystemProcessEntry]?
    private let readSystemTable: SystemTableReader
    private var includeSystem = false
    private var systemBaselines: [Int32: (cpu: Double, time: Double)] = [:]
    private var systemSamples: [ProcessSample] = []
    private var systemCovered: Set<Int32> = []
    private var lastSystemRead = -Double.infinity
    /// Spawning ps costs about 30 ms of CPU, so it runs at most this often.
    private let systemReadInterval: Double

    public typealias NetworkTableReader = @Sendable () async -> [ProcessNetworkCounters]?
    private let readNetworkTable: NetworkTableReader
    private var includeNetwork = false
    private var networkBaselines: [Int32: (bytesIn: UInt64, bytesOut: UInt64, time: Double)] = [:]
    private var networkPaths: [Int32: String] = [:]

    public typealias GPUTableReader = @Sendable () -> [ProcessGPUTime]
    private let readGPUTable: GPUTableReader
    private var includeGPU = false
    private var gpuBaselines: [Int32: (nanoseconds: UInt64, time: Double)] = [:]
    private var gpuPaths: [Int32: String] = [:]

    typealias UsageReader = @Sendable (Int32) -> rusage_info_v6?
    private let readUsage: UsageReader

    public init(logicalCores: Int = ProcessInfo.processInfo.activeProcessorCount, listLength: Int = 25,
                systemReadInterval: Double = 2.5, readSystemTable: @escaping SystemTableReader = { await SystemProcessTable.read() },
                readNetworkTable: @escaping NetworkTableReader = { await NetworkProcessTable.read() },
                readGPUTable: @escaping GPUTableReader = { GPUProcessTable.read() }) {
        self.init(logicalCores: logicalCores, listLength: listLength, systemReadInterval: systemReadInterval,
                  readSystemTable: readSystemTable, readNetworkTable: readNetworkTable, readGPUTable: readGPUTable,
                  readUsage: { ProcessCollector.usage(of: $0) })
    }

    init(logicalCores: Int, listLength: Int, systemReadInterval: Double, readSystemTable: @escaping SystemTableReader,
         readNetworkTable: @escaping NetworkTableReader, readGPUTable: @escaping GPUTableReader, readUsage: @escaping UsageReader) {
        self.readUsage = readUsage
        self.readNetworkTable = readNetworkTable
        self.readGPUTable = readGPUTable
        self.logicalCores = max(1, logicalCores)
        self.listLength = listLength
        self.systemReadInterval = systemReadInterval
        self.readSystemTable = readSystemTable
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        self.timebase = (UInt64(max(1, info.numer)), UInt64(max(1, info.denom)))
    }

    public func resetBaseline() {
        baselines.removeAll(keepingCapacity: true)
        systemBaselines.removeAll()
        systemSamples = []
        lastSystemRead = -.infinity
    }

    /// Per-app network usage costs a `nettop` run per sample, so it is measured only while
    /// something shows it (the Network menu or page).
    public func setIncludeNetwork(_ include: Bool) {
        guard include != includeNetwork else { return }
        includeNetwork = include
        networkBaselines.removeAll()
        networkPaths.removeAll()
    }

    /// Per-app GPU use walks the GPU's client objects each sample, so it is measured only
    /// while something shows it (the GPU menu or the CPU & GPU page).
    public func setIncludeGPU(_ include: Bool) {
        guard include != includeGPU else { return }
        includeGPU = include
        gpuBaselines.removeAll()
        gpuPaths.removeAll()
    }

    public func setIncludeSystemProcesses(_ include: Bool) {
        guard include != includeSystem else { return }
        includeSystem = include
        systemBaselines.removeAll()
        systemSamples = []
        systemCovered = []
        lastSystemRead = -.infinity
    }

    public func collect(at instant: SampleInstant) async -> DomainSample? {
        let pids = Self.allPIDs()
        guard !pids.isEmpty else { return nil }
        let now = instant.monotonic
        var samples: [ProcessSample] = []
        samples.reserveCapacity(pids.count)
        var inaccessible = 0
        var inaccessiblePIDs = Set<Int32>([0])   // kernel_task is never readable directly
        var seen = Set<Int32>()
        seen.reserveCapacity(pids.count)

        for pid in pids where pid > 0 {
            guard let info = readUsage(pid) else { inaccessible += 1; inaccessiblePIDs.insert(pid); continue }
            seen.insert(pid)

            let cpu = toNanoseconds(info.ri_user_time &+ info.ri_system_time)
            let wakeups = info.ri_pkg_idle_wkups &+ info.ri_interrupt_wkups
            let current = Baseline(cpuTime: cpu, diskRead: info.ri_diskio_bytesread, diskWrite: info.ri_diskio_byteswritten,
                                   energy: info.ri_energy_nj, wakeups: wakeups, time: now, started: info.ri_proc_start_abstime)
            defer { baselines[pid] = current }

            guard let previous = baselines[pid] else { continue }
            let elapsed = now - previous.time
            guard previous.started == current.started,
                  let cpuDelta = CounterMath.delta(previous: previous.cpuTime, current: cpu) else {
                identities[pid] = nil   // PID reused by another process: refresh identity
                continue
            }
            // A stale baseline (the list was hidden for a while) gives no rate this time, but
            // the process is the same one, so its name stays cached.
            guard elapsed > 0.05, elapsed < 60 else { continue }
            let readDelta = CounterMath.delta(previous: previous.diskRead, current: current.diskRead) ?? 0
            let writeDelta = CounterMath.delta(previous: previous.diskWrite, current: current.diskWrite) ?? 0
            let energyDelta = CounterMath.delta(previous: previous.energy, current: current.energy)
            let wakeDelta = CounterMath.delta(previous: previous.wakeups, current: wakeups) ?? 0

            let identity = identities[pid] ?? resolveIdentity(pid)
            identities[pid] = identity

            samples.append(ProcessSample(
                pid: pid, name: identity.name, executablePath: identity.path,
                cpuCores: Double(cpuDelta) / 1e9 / elapsed,
                memoryBytes: info.ri_phys_footprint,
                diskReadPerSecond: Double(readDelta) / elapsed,
                diskWritePerSecond: Double(writeDelta) / elapsed,
                energyNanojoulesPerSecond: energyDelta.map { Double($0) / elapsed },
                wakeupsPerSecond: Double(wakeDelta) / elapsed))
        }

        // Forget exited processes so the tables never grow without bound.
        if baselines.count > seen.count {
            baselines = baselines.filter { seen.contains($0.key) }
            identities = identities.filter { seen.contains($0.key) }
        }
        var systemCount = 0
        if includeSystem {
            await refreshSystemSamples(eligible: inaccessiblePIDs, now: now)
            let covered = systemCovered.intersection(inaccessiblePIDs)
            systemCount = covered.count
            inaccessible = max(0, inaccessible - covered.subtracting([0]).count)
            samples += systemSamples.filter { inaccessiblePIDs.contains($0.pid) }
        }
        let byNetwork = includeNetwork ? await networkUsage(now: now) : nil
        let byGPU = includeGPU ? gpuUsage(now: now) : nil
        guard !samples.isEmpty else { return nil }

        func top(_ key: @escaping (ProcessSample) -> Double) -> [ProcessSample] {
            Array(samples.lazy.filter { key($0) > 0 }.sorted { key($0) > key($1) }.prefix(listLength))
        }
        return .processes(ProcessSnapshot(
            byCPU: top { $0.cpuCores },
            byMemory: top { Double($0.memoryBytes) },
            byDisk: top { $0.diskReadPerSecond + $0.diskWritePerSecond },
            byEnergy: top { $0.energyNanojoulesPerSecond ?? 0 },
            measuredCount: seen.count, inaccessibleCount: inaccessible, logicalCoreCount: logicalCores,
            systemCount: systemCount, byNetwork: byNetwork, byGPU: byGPU))
    }

    /// GPU-time deltas grouped by app and ranked by current use. Every app with a GPU
    /// client is included, idle ones at zero, ordered by total GPU time. Nil on the first read.
    private func gpuUsage(now: Double) -> [AppGPUUsage]? {
        let table = readGPUTable()
        let hadBaseline = !gpuBaselines.isEmpty
        var baselines: [Int32: (nanoseconds: UInt64, time: Double)] = [:]
        var groups: [String: AppGPUUsage] = [:]
        for row in table {
            baselines[row.pid] = (row.nanoseconds, now)
            var fraction = 0.0
            if let previous = gpuBaselines[row.pid] {
                let elapsed = now - previous.time
                if elapsed > 0.05, elapsed < 120, let delta = CounterMath.delta(previous: previous.nanoseconds, current: row.nanoseconds) {
                    fraction = Double(delta) / 1e9 / elapsed
                }
            }
            let path = gpuPaths[row.pid] ?? Self.executablePath(row.pid)
            if let path { gpuPaths[row.pid] = path }
            let app = Self.appIdentity(path: path, fallbackName: row.shortName)
            var usage = groups[app.key] ?? AppGPUUsage(name: app.name, path: app.path, fraction: 0, processCount: 0)
            usage.fraction += fraction
            usage.processCount += 1
            usage.totalSeconds += Double(row.nanoseconds) / 1e9
            groups[app.key] = usage
        }
        gpuBaselines = baselines
        gpuPaths = gpuPaths.filter { baselines[$0.key] != nil }
        guard hadBaseline else { return nil }
        let ranked = groups.values.sorted { a, b in
            if a.fraction != b.fraction { return a.fraction > b.fraction }
            if a.totalSeconds != b.totalSeconds { return a.totalSeconds > b.totalSeconds }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        return Array(ranked.prefix(listLength))
    }

    /// Byte-count deltas from `nettop`, grouped by app so helpers count toward their app.
    /// Apps are ranked by their current rate. Every app with network connections is included,
    /// idle ones at zero, so the list keeps a steady length; idle apps are ordered by how much
    /// they have transferred over their open connections.
    /// Returns nil on the first read (no baseline yet) or if nettop fails.
    private func networkUsage(now: Double) async -> [AppNetworkUsage]? {
        guard let table = await readNetworkTable() else { return nil }
        let hadBaseline = !networkBaselines.isEmpty
        var baselines: [Int32: (bytesIn: UInt64, bytesOut: UInt64, time: Double)] = [:]
        var groups: [String: AppNetworkUsage] = [:]
        for row in table {
            baselines[row.pid] = (row.bytesIn, row.bytesOut, now)
            var inRate = 0.0, outRate = 0.0
            if let previous = networkBaselines[row.pid] {
                let elapsed = now - previous.time
                if elapsed > 0.05, elapsed < 120 {
                    // Totals drop when connections close; count that interval as no traffic.
                    inRate = Double(CounterMath.delta(previous: previous.bytesIn, current: row.bytesIn) ?? 0) / elapsed
                    outRate = Double(CounterMath.delta(previous: previous.bytesOut, current: row.bytesOut) ?? 0) / elapsed
                }
            }
            let path = networkPaths[row.pid] ?? Self.executablePath(row.pid)
            if let path { networkPaths[row.pid] = path }
            let app = Self.appIdentity(path: path, fallbackName: row.shortName)
            var usage = groups[app.key] ?? AppNetworkUsage(name: app.name, path: app.path, inPerSecond: 0, outPerSecond: 0, processCount: 0)
            usage.inPerSecond += inRate
            usage.outPerSecond += outRate
            usage.processCount += 1
            usage.totalBytes &+= row.bytesIn &+ row.bytesOut
            groups[app.key] = usage
        }
        networkBaselines = baselines
        networkPaths = networkPaths.filter { baselines[$0.key] != nil }
        guard hadBaseline else { return nil }

        let ranked = groups.values.sorted { a, b in
            if a.totalPerSecond != b.totalPerSecond { return a.totalPerSecond > b.totalPerSecond }
            if a.totalBytes != b.totalBytes { return a.totalBytes > b.totalBytes }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        return Array(ranked.prefix(listLength))
    }

    static func executablePath(_ pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(4 * MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(cBuffer: buffer) : nil
    }

    /// Groups a process under the outermost app bundle in its path, so "Google Chrome Helper
    /// (Renderer)" counts toward Google Chrome. Standalone executables stand alone.
    static func appIdentity(path: String?, fallbackName: String) -> (key: String, name: String, path: String?) {
        guard let path else { return ("name:" + fallbackName, fallbackName, nil) }
        if let range = path.range(of: ".app/") ?? (path.hasSuffix(".app") ? path.range(of: ".app", options: .backwards) : nil) {
            let bundle = String(path[..<range.lowerBound]) + ".app"
            let name = ((bundle as NSString).lastPathComponent as NSString).deletingPathExtension
            return (bundle, name, bundle)
        }
        return (path, (path as NSString).lastPathComponent, path)
    }

    /// Reads `/bin/ps` (at most every `systemReadInterval`) and turns CPU-time deltas into
    /// usage for processes `proc_pid_rusage` can't read.
    private func refreshSystemSamples(eligible: Set<Int32>, now: Double) async {
        guard now - lastSystemRead >= systemReadInterval else { return }
        lastSystemRead = now
        guard let table = await readSystemTable() else {
            systemSamples = []
            systemCovered = []
            return
        }
        var samples: [ProcessSample] = []
        var baselines: [Int32: (cpu: Double, time: Double)] = [:]
        var covered = Set<Int32>()
        for entry in table where eligible.contains(entry.pid) {
            covered.insert(entry.pid)
            baselines[entry.pid] = (entry.cpuSeconds, now)
            guard let previous = systemBaselines[entry.pid] else { continue }
            let elapsed = now - previous.time
            guard elapsed > 0.05, elapsed < 120, entry.cpuSeconds >= previous.cpu else { continue }
            let identity = Self.identity(forPath: entry.path, pid: entry.pid)
            samples.append(ProcessSample(
                pid: entry.pid, name: identity.name, executablePath: entry.path,
                cpuCores: (entry.cpuSeconds - previous.cpu) / elapsed, memoryBytes: entry.residentBytes,
                diskReadPerSecond: 0, diskWritePerSecond: 0, energyNanojoulesPerSecond: nil, wakeupsPerSecond: 0,
                isSystem: true))
        }
        systemBaselines = baselines
        systemSamples = samples
        systemCovered = covered
    }

    static func usage(of pid: Int32) -> rusage_info_v6? {
        var info = rusage_info_v6()
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
        }
        return status == 0 ? info : nil
    }

    private func toNanoseconds(_ machTime: UInt64) -> UInt64 {
        machTime.multipliedFullWidth(by: timebase.numer).low / timebase.denom
    }

    /// Display name for an executable path: an app's name for its main executable, otherwise
    /// the executable's own name.
    static func identity(forPath path: String, pid: Int32) -> (name: String, path: String) {
        if let range = path.range(of: ".app/Contents/MacOS/") {
            let appPath = String(path[..<range.lowerBound])
            let appName = (appPath as NSString).lastPathComponent
            let executable = (path as NSString).lastPathComponent
            if !path[range.upperBound...].contains("/") && !appName.isEmpty { return (appName, path) }
            return (executable, path)
        }
        let name = (path as NSString).lastPathComponent
        return (name.isEmpty ? "PID \(pid)" : name, path)
    }

    private func resolveIdentity(_ pid: Int32) -> Identity {
        if let path = Self.executablePath(pid) {
            let identity = Self.identity(forPath: path, pid: pid)
            return Identity(name: identity.name, path: path)
        }
        var nameBuffer = [CChar](repeating: 0, count: 256)
        if proc_name(pid, &nameBuffer, UInt32(nameBuffer.count)) > 0 {
            return Identity(name: String(cBuffer: nameBuffer), path: nil)
        }
        return Identity(name: "PID \(pid)", path: nil)
    }

    static func allPIDs() -> [Int32] {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { return [] }
        var pids = [Int32](repeating: 0, count: Int(estimate) + 64)
        let count = pids.withUnsafeMutableBytes { buffer in
            proc_listallpids(buffer.baseAddress, Int32(buffer.count))
        }
        guard count > 0 else { return [] }
        return Array(pids.prefix(Int(count)))
    }
}
