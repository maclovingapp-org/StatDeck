import Foundation
import Testing
@testable import StatDeckCore

/// Exercises the real collectors against this Mac's hardware. Enabled with
/// STATDECK_LIVE_TESTS=1 so CI and fixture-only runs stay deterministic.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["STATDECK_LIVE_TESTS"] == "1"), .serialized)
struct LiveCollectorTests {
    private func twice(_ collector: some MetricCollector) async -> DomainSample? {
        _ = await collector.collect(at: .now())
        try? await Task.sleep(for: .milliseconds(1100))
        return await collector.collect(at: .now())
    }

    @Test func cpu() async throws {
        let telemetry = PowerTelemetry()
        let collector = CPUCollector(telemetry: telemetry)
        guard case .cpu(let cpu) = await twice(collector) else { Issue.record("no CPU sample"); return }
        #expect(cpu.cores.count == cpu.logicalCoreCount)
        #expect((0...1).contains(cpu.total))
        #expect(cpu.loadAverage.count == 3)
        print("CPU total \(cpu.total) clusters:", cpu.clusters.map { "\($0.cluster.name)=\($0.cluster.coreIDs.count) \($0.usage) f=\(String(describing: $0.frequencyMHz.value)) \($0.frequencyMHz.availability)" })
    }

    @Test func memory() async throws {
        guard case .memory(let memory) = await twice(MemoryCollector()) else { Issue.record("no memory"); return }
        #expect(memory.physical > 0)
        #expect(memory.used <= memory.physical)
        print("Memory used \(DeckFormat.bytes(memory.used)) of \(DeckFormat.bytes(memory.physical)) pressure \(memory.pressure) level \(memory.pressureLevel) swap \(memory.swapUsed)")
    }

    @Test func processes() async throws {
        guard case .processes(let p) = await twice(ProcessCollector()) else { Issue.record("no processes"); return }
        #expect(p.measuredCount > 0)
        print("Processes measured \(p.measuredCount) inaccessible \(p.inaccessibleCount) top:", p.byCPU.prefix(3).map { "\($0.name) \($0.cpuCores)" }, p.byMemory.prefix(3).map { "\($0.name) \(DeckFormat.bytes($0.memoryBytes))" })
    }

    @Test func gpu() async throws {
        guard case .gpu(let gpu) = await twice(GPUCollector(telemetry: PowerTelemetry())) else { Issue.record("no GPU"); return }
        #expect(!gpu.devices.isEmpty)
        for d in gpu.devices { print("GPU \(d.name) util \(String(describing: d.utilization.value)) freq \(d.frequencyMHz) power \(d.powerWatts)") }
    }

    @Test func disks() async throws {
        let collector = DiskCollector()
        guard case .disks(let disks) = await twice(collector) else { Issue.record("no disks"); return }
        #expect(disks.volumes.contains { $0.isRootVolume })
        for v in disks.volumes { print("Volume \(v.name) \(v.mountPoint) \(v.fileSystem) \(v.kind) free \(DeckFormat.bytes(v.free)) important \(v.availableForImportantUsage.map { DeckFormat.bytes($0) } ?? "-") whole \(v.wholeDiskBSDName ?? "-") conn \(v.connection ?? "-")") }
        for d in disks.devices { print("Device \(d.bsdName) \(d.model ?? "-") r \(d.readBytesPerSecond) w \(d.writeBytesPerSecond)") }
        guard case .diskHealth(let health) = await DiskHealthCollector().collect(at: .now()) else { Issue.record("no health"); return }
        for h in health.disks { print("Health \(h.bsdName) \(h.model ?? "-") \(h.status) temp \(String(describing: h.temperatureCelsius)) used \(String(describing: h.percentageUsed))") }
    }

    @Test func network() async throws {
        guard case .network(let net) = await twice(NetworkCollector()) else { Issue.record("no network"); return }
        print("Network primary \(net.primaryInterface ?? "-") router \(net.router ?? "-") reach \(net.reachability) in \(net.inBytesPerSecond) out \(net.outBytesPerSecond)")
        for i in net.interfaces where i.isUp { print("  \(i.bsdName) \(i.displayName) \(i.kind) \(i.addresses.map(\.address))") }
        let latency = LatencyCollector(targets: [LatencyCollector.routerTarget])
        if case .latency(let l) = await latency.collect(at: .now()) { print("Latency", l.results) }
        if case .wifi(let w) = await WiFiCollector(locationAuthorized: { false }).collect(at: .now()) { print("WiFi", String(describing: w)) }
    }

    @Test func sensorsAndPower() async throws {
        let telemetry = PowerTelemetry()
        let sensors = SensorCollector(telemetry: telemetry, topology: .discover())
        guard case .sensors(let s) = await twice(sensors) else { Issue.record("no sensors"); return }
        print("Sensors \(s.readings.count) fans \(s.fans.map { "\($0.name) \($0.rpm)" }) hotspot \(String(describing: s.socHotspot.value)) system \(s.systemPowerWatts) cpuW \(s.cpuPowerWatts) gpuW \(s.gpuPowerWatts)")
        print("Providers", s.providers.map { "\($0.source) \($0.availability.label) \($0.readingCount)" })
        print("Freq", s.cpuClusterFrequencies, s.gpuFrequencyMHz)
        guard case .power(let p) = await PowerCollector().collect(at: .now()) else { Issue.record("no power"); return }
        print("Power \(p.source) mode \(p.energyMode) battery \(String(describing: p.battery)) adapter \(String(describing: p.adapter))")
        if case .accessories(let a) = await AccessoryCollector(bluetooth: nil).collect(at: .now()) {
            print("Accessories", a.accessories.map { "\($0.category) \($0.levels)" })
        }
    }
}
