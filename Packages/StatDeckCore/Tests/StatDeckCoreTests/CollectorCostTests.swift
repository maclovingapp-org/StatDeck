import Foundation
import Testing
@testable import StatDeckCore

/// Measures each real collector's cost per sample on this Mac (STATDECK_LIVE_TESTS=1).
@Suite(.enabled(if: ProcessInfo.processInfo.environment["STATDECK_LIVE_TESTS"] == "1"), .serialized)
struct CollectorCostTests {
    private func cost(_ name: String, _ collector: some MetricCollector, runs: Int = 15) async {
        _ = await collector.collect(at: .now())
        var usage = rusage(); getrusage(RUSAGE_SELF, &usage)
        let cpuStart = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
        let clock = ContinuousClock(); let start = clock.now
        for _ in 0..<runs { _ = await collector.collect(at: .now()) }
        let wall = clock.now - start
        getrusage(RUSAGE_SELF, &usage)
        let cpuEnd = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
        print(String(format: "COST %-12@ wall %.2f ms  cpu %.2f ms per sample", name as NSString,
                     Double(wall.components.attoseconds) / 1e15 / Double(runs) + Double(wall.components.seconds) * 1000 / Double(runs),
                     (cpuEnd - cpuStart) * 1000 / Double(runs)))
    }

    @Test func telemetrySampleCost() async {
        let telemetry = PowerTelemetry()
        _ = await telemetry.reading(maxAge: 0)
        try? await Task.sleep(for: .milliseconds(200))
        _ = await telemetry.reading(maxAge: 0)
        var total = 0.0
        for _ in 0..<10 {
            try? await Task.sleep(for: .milliseconds(150))
            var usage = rusage(); getrusage(RUSAGE_SELF, &usage)
            let a = Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6 + Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            _ = await telemetry.reading(maxAge: 0)
            getrusage(RUSAGE_SELF, &usage)
            total += Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6 + Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) - a
        }
        print(String(format: "COST telemetry-sample cpu %.2f ms", total * 100))
    }

    @Test func perCollectorCost() async {
        let telemetry = PowerTelemetry()
        let topology = CPUTopology.discover()
        await cost("cpu", CPUCollector(topology: topology, telemetry: nil))
        await cost("telemetry", CPUCollector(topology: topology, telemetry: telemetry))
        await cost("gpu", GPUCollector(telemetry: nil))
        await cost("processes", ProcessCollector())
        await cost("memory", MemoryCollector())
        await cost("disks", DiskCollector())
        await cost("network", NetworkCollector())
        await cost("wifi", WiFiCollector(locationAuthorized: { false }))
        await cost("sensors", SensorCollector(telemetry: nil, topology: topology))
        await cost("power", PowerCollector())
    }
}
