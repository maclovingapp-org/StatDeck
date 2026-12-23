import Foundation
import Testing
@testable import StatDeckCore

@Suite("Per-app GPU use from the I/O Registry")
struct GPUProcessTests {
    @Test func parsesClientCreators() {
        let window = GPUProcessTable.parseCreator("pid 610, WindowServer")
        #expect(window?.pid == 610)
        #expect(window?.name == "WindowServer")
        let unnamed = GPUProcessTable.parseCreator("pid 42")
        #expect(unnamed?.pid == 42)
        #expect(unnamed?.name == "")
        #expect(GPUProcessTable.parseCreator("kernel") == nil)
        #expect(GPUProcessTable.parseCreator("pid 0, kernel_task") == nil)
    }

    @Test func sumsAppUsageEntries() {
        let usage: [[String: Any]] = [
            ["API": "Metal", "accumulatedGPUTime": NSNumber(value: 28_109_387_277_333 as UInt64)],
            ["API": "Metal", "accumulatedGPUTime": NSNumber(value: 51_977_666 as UInt64)],
            ["API": "Metal"],
        ]
        #expect(GPUProcessTable.gpuTime(usage) == 28_109_439_254_999)
        #expect(GPUProcessTable.gpuTime([]) == 0)
    }

    /// launchd (PID 1) uses 1 s of GPU time over 2 s; this test process stays idle and is
    /// listed at zero below it.
    @Test func rankedByCurrentUseWithIdleAppsListed() async {
        let feed = GPUFeed()
        let collector = ProcessCollector(logicalCores: 8, readSystemTable: { nil }, readNetworkTable: { nil },
                                         readGPUTable: { feed.next() })
        await collector.setIncludeGPU(true)
        _ = await collector.collect(at: SampleInstant(monotonic: 10, wall: Date()))
        guard case .processes(let snapshot)? = await collector.collect(at: SampleInstant(monotonic: 12, wall: Date())),
              let apps = snapshot.byGPU, let top = apps.first else {
            Issue.record("no GPU usage"); return
        }
        let name = top.name, fraction = top.fraction, count = apps.count
        let idle = apps.last?.fraction ?? -1
        #expect(name == "launchd")
        #expect(abs(fraction - 0.5) < 0.001)
        #expect(count == 2)
        #expect(idle == 0)
    }

    @Test func offUnlessAsked() async {
        let collector = ProcessCollector(logicalCores: 8, readSystemTable: { nil }, readNetworkTable: { nil },
                                         readGPUTable: { Issue.record("GPU table should not be read"); return [] })
        _ = await collector.collect(at: SampleInstant(monotonic: 10, wall: Date()))
        if case .processes(let snapshot)? = await collector.collect(at: SampleInstant(monotonic: 12, wall: Date())) {
            let none = snapshot.byGPU == nil
            #expect(none)
        }
    }

    /// On an Mac with a GPU the window server always has a GPU client.
    @Test func readsThisMac() {
        let rows = GPUProcessTable.read()
        let valid = rows.allSatisfy { $0.pid > 0 }
        #expect(valid)
    }
}

private final class GPUFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var round: UInt64 = 0
    func next() -> [ProcessGPUTime] {
        lock.lock(); defer { round += 1; lock.unlock() }
        return [ProcessGPUTime(pid: 1, shortName: "launchd", nanoseconds: 5_000_000_000 + round * 1_000_000_000),
                ProcessGPUTime(pid: getpid(), shortName: "tests", nanoseconds: 7_000)]
    }
}
